/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#include "networkcontroller.h"

#include "iconutil.h"
#include "radiohub.h"

#include <KFormat>

#include <QDesktopServices>
#include <QPointer>
#include <QUrl>

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include <iphlpapi.h>
#include <netioapi.h>
#include <netlistmgr.h>
#include <wlanapi.h>

#include <algorithm>
#include <climits>
#include <memory>

namespace
{
QString ssidToString(const DOT11_SSID &ssid)
{
    const auto len = std::min<ULONG>(ssid.uSSIDLength, DOT11_SSID_MAX_LENGTH);
    return QString::fromUtf8(reinterpret_cast<const char *>(ssid.ucSSID), static_cast<qsizetype>(len));
}

// plasma-nm's signal buckets (0, 20, ... 100).
int signalBucket(int signal)
{
    if (signal >= 90) {
        return 100;
    }
    if (signal >= 70) {
        return 80;
    }
    if (signal >= 50) {
        return 60;
    }
    if (signal >= 30) {
        return 40;
    }
    if (signal >= 10) {
        return 20;
    }
    return 0;
}

// Older Breeze: network-wireless-connected-00/25/50/75/100.
QString quarterBucket(int signal)
{
    if (signal >= 88) {
        return QStringLiteral("100");
    }
    if (signal >= 63) {
        return QStringLiteral("75");
    }
    if (signal >= 38) {
        return QStringLiteral("50");
    }
    if (signal >= 13) {
        return QStringLiteral("25");
    }
    return QStringLiteral("00");
}

bool isWlanBusy(WLAN_INTERFACE_STATE state)
{
    return state == wlan_interface_state_associating || state == wlan_interface_state_discovering || state == wlan_interface_state_authenticating;
}
}

// Native Wifi notifications arrive on a thread pool thread; hand them to
// the GUI thread, which refreshes once for a burst of them.
struct WlanCallback {
    static void WINAPI notify(PWLAN_NOTIFICATION_DATA data, PVOID context)
    {
        if (!data || data->NotificationSource != WLAN_NOTIFICATION_SOURCE_ACM) {
            return;
        }
        auto *self = static_cast<NetworkController *>(context);
        QMetaObject::invokeMethod(
            self,
            [self] {
                self->m_kickTimer.start();
            },
            Qt::QueuedConnection);
    }
};

// ---- WifiNetworkModel ---------------------------------------------------

int WifiNetworkModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : static_cast<int>(m_networks.size());
}

QVariant WifiNetworkModel::data(const QModelIndex &index, int role) const
{
    if (!checkIndex(index, CheckIndexOption::IndexIsValid | CheckIndexOption::ParentIsInvalid)) {
        return {};
    }
    const Network &n = m_networks[static_cast<size_t>(index.row())];
    switch (role) {
    case Qt::DisplayRole:
    case SsidRole:
        return n.ssid;
    case SignalRole:
        return n.signal;
    case SecuredRole:
        return n.secured;
    case ConnectedRole:
        return n.connected;
    case ConnectingRole:
        return n.connecting;
    case SavedRole:
        return !n.profile.isEmpty();
    case IconNameRole:
        return n.iconName;
    case WiredRole:
        return n.wired;
    }
    return {};
}

QHash<int, QByteArray> WifiNetworkModel::roleNames() const
{
    return {
        {SsidRole, "Ssid"},
        {SignalRole, "Signal"},
        {SecuredRole, "Secured"},
        {ConnectedRole, "Connected"},
        {ConnectingRole, "Connecting"},
        {SavedRole, "Saved"},
        {IconNameRole, "IconName"},
        {WiredRole, "Wired"},
    };
}

void WifiNetworkModel::setNetworks(std::vector<Network> networks)
{
    const bool sameRows = networks.size() == m_networks.size()
        && std::equal(networks.begin(), networks.end(), m_networks.begin(), [](const Network &a, const Network &b) {
               return a.ssid == b.ssid;
           });
    if (sameRows) {
        for (size_t i = 0; i < networks.size(); ++i) {
            if (!(networks[i] == m_networks[i])) {
                m_networks[i] = networks[i];
                const QModelIndex idx = index(static_cast<int>(i));
                Q_EMIT dataChanged(idx, idx);
            }
        }
        return;
    }
    const auto oldCount = m_networks.size();
    beginResetModel();
    m_networks = std::move(networks);
    endResetModel();
    if (oldCount != m_networks.size()) {
        Q_EMIT countChanged();
    }
}

// ---- NetworkController --------------------------------------------------

NetworkController::NetworkController(QObject *parent)
    : QObject(parent)
    , m_networks(new WifiNetworkModel(this))
{
    // Qt has already made the GUI thread a COM apartment.
    HRESULT hr = CoCreateInstance(__uuidof(NetworkListManager), nullptr, CLSCTX_ALL, __uuidof(INetworkListManager), reinterpret_cast<void **>(&m_nlm));
    if (FAILED(hr)) {
        m_nlm = nullptr;
    }

    openWlan();

    auto *hub = RadioHub::instance();
    connect(hub, &RadioHub::radiosChanged, this, [this] {
        if (m_pendingWifi >= 0 && (RadioHub::instance()->wifiState() == RadioOn) == (m_pendingWifi == 1)) {
            m_pendingWifi = -1;
        }
        Q_EMIT statusChanged();
    });
    connect(hub, &RadioHub::radioSet, this, [this](int kind, bool, bool ok) {
        if (kind == 0 && !ok) {
            m_pendingWifi = -1; // Windows refused; show the real state again
            Q_EMIT statusChanged();
        }
    });

    m_kickTimer.setSingleShot(true);
    m_kickTimer.setInterval(250);
    connect(&m_kickTimer, &QTimer::timeout, this, &NetworkController::refresh);

    connect(&m_timer, &QTimer::timeout, this, &NetworkController::refresh);
    m_timer.start(3000);

    // Rescan every 15 s while the popup is open (Windows itself scans
    // about once a minute in the background).
    connect(&m_listTimer, &QTimer::timeout, this, &NetworkController::scan);
    m_listTimer.setInterval(15000);

    m_trafficClock.start();
    refresh();
}

NetworkController::~NetworkController()
{
    if (m_wlan) {
        WlanRegisterNotification(m_wlan, WLAN_NOTIFICATION_SOURCE_NONE, TRUE, nullptr, nullptr, nullptr, nullptr);
        WlanCloseHandle(m_wlan, nullptr);
    }
    if (m_nlm) {
        m_nlm->Release();
    }
}

void NetworkController::openWlan()
{
    DWORD version = 0;
    HANDLE handle = nullptr;
    if (WlanOpenHandle(2, nullptr, &version, &handle) != ERROR_SUCCESS) {
        return; // WLAN AutoConfig service not running (no Wi-Fi hardware)
    }
    m_wlan = handle;
    WlanRegisterNotification(handle, WLAN_NOTIFICATION_SOURCE_ACM, TRUE, &WlanCallback::notify, this, nullptr, nullptr);
}

void NetworkController::refresh()
{
    const qint64 elapsed = m_trafficClock.restart();
    refreshWifi();
    refreshAdapters();

    if (m_active) {
        updateTraffic(m_wired, m_wiredConnected ? m_wiredLuid : 0, elapsed);
        updateTraffic(m_wifi, m_wifiConnected ? m_wifiLuid : 0, elapsed);
        Q_EMIT trafficChanged();
        refreshNetworkList();
    }
    Q_EMIT statusChanged();
}

void NetworkController::refreshAdapters()
{
    ULONG size = 16 * 1024;
    std::unique_ptr<char[]> buffer;
    ULONG rc = ERROR_BUFFER_OVERFLOW;
    const ULONG flags = GAA_FLAG_INCLUDE_GATEWAYS | GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    for (int attempt = 0; attempt < 3 && rc == ERROR_BUFFER_OVERFLOW; ++attempt) {
        buffer.reset(new char[size]);
        rc = GetAdaptersAddresses(AF_UNSPEC, flags, nullptr, reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buffer.get()), &size);
    }

    bool wiredConnected = false;
    QString wiredName;
    quint64 wiredLuid = 0;
    ULONG wiredMetric = ULONG_MAX;
    ULONG wifiMetric = ULONG_MAX;

    if (rc == ERROR_SUCCESS) {
        for (auto *a = reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buffer.get()); a; a = a->Next) {
            if (a->OperStatus != IfOperStatusUp || !a->FirstGatewayAddress) {
                continue;
            }
            const ULONG metric = std::min(a->Ipv4Metric ? a->Ipv4Metric : ULONG_MAX, a->Ipv6Metric ? a->Ipv6Metric : ULONG_MAX);
            if (a->IfType == IF_TYPE_ETHERNET_CSMACD) {
                if (metric < wiredMetric) {
                    wiredMetric = metric;
                    wiredConnected = true;
                    wiredName = QString::fromWCharArray(a->FriendlyName);
                    wiredLuid = a->Luid.Value;
                }
            } else if (a->IfType == IF_TYPE_IEEE80211) {
                if (m_wifiLuid == 0 || a->Luid.Value == m_wifiLuid) {
                    wifiMetric = std::min(wifiMetric, metric);
                    if (m_wifiLuid == 0) {
                        m_wifiLuid = a->Luid.Value;
                    }
                }
            }
        }
    }

    m_wiredConnected = wiredConnected;
    m_wiredName = wiredName;
    m_wiredLuid = wiredLuid;

    const bool wifiUp = m_wifiConnected && wifiMetric != ULONG_MAX;
    if (wiredConnected && (!wifiUp || wiredMetric <= wifiMetric)) {
        m_primaryType = Wired;
    } else if (m_wifiConnected) {
        m_primaryType = Wireless;
    } else if (m_wifiConnecting) {
        m_primaryType = NoConnection;
    } else {
        m_primaryType = NoConnection;
    }

    if (m_primaryType == NoConnection) {
        m_connectivity = NoConnectivity;
    } else if (m_nlm) {
        NLM_CONNECTIVITY c = NLM_CONNECTIVITY_DISCONNECTED;
        if (SUCCEEDED(m_nlm->GetConnectivity(&c))) {
            m_connectivity = (c & (NLM_CONNECTIVITY_IPV4_INTERNET | NLM_CONNECTIVITY_IPV6_INTERNET)) ? Internet : LocalOnly;
        } else {
            m_connectivity = Internet;
        }
    } else {
        m_connectivity = Internet;
    }
}

void NetworkController::refreshWifi()
{
    m_wifiInterface = false;
    m_wifiConnected = false;
    m_wifiConnecting = false;
    m_wifiSsid.clear();
    m_wifiSignal = 0;
    m_wifiSecured = false;
    if (!m_wlan) {
        openWlan();
        if (!m_wlan) {
            return;
        }
    }

    PWLAN_INTERFACE_INFO_LIST list = nullptr;
    if (WlanEnumInterfaces(m_wlan, nullptr, &list) != ERROR_SUCCESS || !list) {
        return;
    }
    // Prefer a connected (or connecting) interface when there are several.
    const WLAN_INTERFACE_INFO *chosen = nullptr;
    for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
        const auto &info = list->InterfaceInfo[i];
        if (!chosen || info.isState == wlan_interface_state_connected || (isWlanBusy(info.isState) && chosen->isState != wlan_interface_state_connected)) {
            chosen = &info;
        }
    }
    if (chosen) {
        m_wifiInterface = true;
        NET_LUID luid{};
        if (ConvertInterfaceGuidToLuid(&chosen->InterfaceGuid, &luid) == NO_ERROR) {
            m_wifiLuid = luid.Value;
        }
        m_wifiConnecting = isWlanBusy(chosen->isState);

        if (chosen->isState == wlan_interface_state_connected || m_wifiConnecting) {
            DWORD size = 0;
            PWLAN_CONNECTION_ATTRIBUTES conn = nullptr;
            const DWORD rc = WlanQueryInterface(m_wlan, &chosen->InterfaceGuid, wlan_intf_opcode_current_connection, nullptr, &size,
                                                reinterpret_cast<PVOID *>(&conn), nullptr);
            if (rc == ERROR_SUCCESS && conn) {
                m_wifiSsid = ssidToString(conn->wlanAssociationAttributes.dot11Ssid);
                m_wifiSignal = static_cast<int>(conn->wlanAssociationAttributes.wlanSignalQuality);
                m_wifiSecured = conn->wlanSecurityAttributes.bSecurityEnabled;
                WlanFreeMemory(conn);
                if (!m_wifiSsid.isEmpty()) {
                    m_locationDenied = false;
                }
            } else if (rc == ERROR_ACCESS_DENIED) {
                m_locationDenied = true;
            }
            m_wifiConnected = chosen->isState == wlan_interface_state_connected;
            if (m_wifiConnecting && m_wifiSsid.isEmpty()) {
                m_wifiSsid = m_pendingSsid;
            }
        }
    }
    if (!m_wifiConnecting) {
        m_pendingSsid.clear();
    }
    WlanFreeMemory(list);
}

void NetworkController::refreshNetworkList()
{
    std::vector<WifiNetworkModel::Network> networks;
    if (m_wlan && wifiEnabled()) {
        PWLAN_INTERFACE_INFO_LIST list = nullptr;
        if (WlanEnumInterfaces(m_wlan, nullptr, &list) == ERROR_SUCCESS && list) {
            bool denied = false;
            for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
                PWLAN_AVAILABLE_NETWORK_LIST available = nullptr;
                const DWORD rc = WlanGetAvailableNetworkList(m_wlan, &list->InterfaceInfo[i].InterfaceGuid, 0, nullptr, &available);
                if (rc == ERROR_ACCESS_DENIED) {
                    denied = true;
                }
                if (rc != ERROR_SUCCESS || !available) {
                    continue;
                }
                for (DWORD n = 0; n < available->dwNumberOfItems; ++n) {
                    const auto &net = available->Network[n];
                    const QString ssid = ssidToString(net.dot11Ssid);
                    if (ssid.isEmpty() || !net.bNetworkConnectable) {
                        continue; // hidden network
                    }
                    WifiNetworkModel::Network entry;
                    entry.ssid = ssid;
                    if (net.dwFlags & WLAN_AVAILABLE_NETWORK_HAS_PROFILE) {
                        entry.profile = QString::fromWCharArray(net.strProfileName);
                    }
                    entry.signal = static_cast<int>(net.wlanSignalQuality);
                    entry.secured = net.bSecurityEnabled;
                    entry.connected = (net.dwFlags & WLAN_AVAILABLE_NETWORK_CONNECTED) != 0;
                    entry.connecting = !entry.connected && m_wifiConnecting && ssid == m_wifiSsid;

                    // The same network shows up once per profile and once
                    // without; keep one entry with the best details.
                    auto it = std::find_if(networks.begin(), networks.end(), [&](const auto &other) {
                        return other.ssid == ssid;
                    });
                    if (it == networks.end()) {
                        networks.push_back(entry);
                    } else {
                        it->signal = std::max(it->signal, entry.signal);
                        it->connected = it->connected || entry.connected;
                        it->connecting = it->connecting || entry.connecting;
                        if (it->profile.isEmpty()) {
                            it->profile = entry.profile;
                        }
                    }
                }
                WlanFreeMemory(available);
            }
            WlanFreeMemory(list);
            if (denied != m_locationDenied) {
                m_locationDenied = denied;
            }
        }
    }

    for (auto &n : networks) {
        n.iconName = wifiIconName(n.signal, n.secured);
    }
    // plasma-nm order: active, then saved, then by signal (in steps of 10 so
    // the list does not jump around with every small change), then name.
    std::sort(networks.begin(), networks.end(), [](const auto &a, const auto &b) {
        if (a.wired != b.wired) {
            return a.wired;
        }
        const bool aActive = a.connected || a.connecting;
        const bool bActive = b.connected || b.connecting;
        if (aActive != bActive) {
            return aActive;
        }
        if (a.profile.isEmpty() != b.profile.isEmpty()) {
            return !a.profile.isEmpty();
        }
        if (a.signal / 10 != b.signal / 10) {
            return a.signal > b.signal;
        }
        return a.ssid.localeAwareCompare(b.ssid) < 0;
    });

    if (!m_filterText.isEmpty()) {
        networks.erase(std::remove_if(networks.begin(), networks.end(),
                                      [this](const auto &n) {
                                          return !n.ssid.contains(m_filterText, Qt::CaseInsensitive);
                                      }),
                       networks.end());
    }
    if (m_wiredConnected && (m_filterText.isEmpty() || m_wiredName.contains(m_filterText, Qt::CaseInsensitive))) {
        WifiNetworkModel::Network wired;
        wired.ssid = m_wiredName;
        wired.wired = true;
        wired.connected = true;
        wired.iconName = wiredIconName();
        networks.insert(networks.begin(), wired);
    }
    m_networks->setNetworks(std::move(networks));
}

void NetworkController::setFilterText(const QString &text)
{
    if (m_filterText == text) {
        return;
    }
    m_filterText = text;
    refreshNetworkList();
    Q_EMIT filterTextChanged();
}

void NetworkController::updateTraffic(Traffic &traffic, quint64 luid, qint64 elapsedMs)
{
    if (luid == 0) {
        traffic = {};
        return;
    }
    MIB_IF_ROW2 row{};
    row.InterfaceLuid.Value = luid;
    if (GetIfEntry2(&row) != NO_ERROR) {
        traffic = {};
        return;
    }
    if (traffic.luid == luid && elapsedMs > 0 && row.InOctets >= traffic.inOctets && row.OutOctets >= traffic.outOctets) {
        traffic.download = static_cast<qint64>((row.InOctets - traffic.inOctets) * 1000 / static_cast<quint64>(elapsedMs));
        traffic.upload = static_cast<qint64>((row.OutOctets - traffic.outOctets) * 1000 / static_cast<quint64>(elapsedMs));
    } else {
        traffic.download = 0;
        traffic.upload = 0;
    }
    traffic.luid = luid;
    traffic.inOctets = row.InOctets;
    traffic.outOctets = row.OutOctets;
}

QString NetworkController::wiredIconName() const
{
    if (m_wiredConnected && m_connectivity == LocalOnly && m_primaryType == Wired) {
        return firstThemeIcon({QStringLiteral("network-wired-activated-limited"), QStringLiteral("network-wired-activated")});
    }
    return firstThemeIcon({QStringLiteral("network-wired-activated"), QStringLiteral("network-wired")});
}

bool NetworkController::wifiAvailable() const
{
    const auto *hub = RadioHub::instance();
    return m_wifiInterface || (hub->ready() && hub->wifiState() != RadioMissing);
}

bool NetworkController::wifiEnabled() const
{
    if (m_pendingWifi >= 0 && m_pendingClock.isValid() && m_pendingClock.elapsed() < 10000) {
        return m_pendingWifi == 1;
    }
    const auto *hub = RadioHub::instance();
    if (!hub->ready()) {
        return m_wifiInterface;
    }
    return hub->wifiState() == RadioOn;
}

void NetworkController::setWifiEnabled(bool enabled)
{
    m_pendingWifi = enabled ? 1 : 0;
    m_pendingClock.start();
    RadioHub::instance()->setRadio(0, enabled);
    Q_EMIT statusChanged();
}

bool NetworkController::wifiHardwareBlocked() const
{
    return RadioHub::instance()->wifiState() == RadioHardwareOff;
}

QString NetworkController::wifiIconName(int signal, bool secured)
{
    const QString bucket = QString::number(signalBucket(signal));
    QStringList candidates;
    if (secured) {
        candidates << QStringLiteral("network-wireless-%1-locked").arg(bucket);
    }
    candidates << QStringLiteral("network-wireless-%1").arg(bucket) << QStringLiteral("network-wireless-connected-%1").arg(quarterBucket(signal))
               << QStringLiteral("network-wireless");
    return firstThemeIcon(candidates);
}

QString NetworkController::iconName() const
{
    const bool limited = m_connectivity == LocalOnly;
    switch (m_primaryType) {
    case Wired:
        return wiredIconName();
    case Wireless: {
        const QString bucket = QString::number(signalBucket(m_wifiSignal));
        QStringList candidates;
        if (limited) {
            candidates << QStringLiteral("network-wireless-%1-limited").arg(bucket);
        }
        candidates << QStringLiteral("network-wireless-%1").arg(bucket) << QStringLiteral("network-wireless-connected-%1").arg(quarterBucket(m_wifiSignal))
                   << QStringLiteral("network-wireless");
        return firstThemeIcon(candidates);
    }
    case OtherConnection:
        return firstThemeIcon({QStringLiteral("network-connect"), QStringLiteral("network-wired-activated")});
    case NoConnection:
        break;
    }
    if (m_wifiConnecting) {
        return firstThemeIcon({QStringLiteral("network-wireless-acquiring"), QStringLiteral("network-wireless-connected-00"), QStringLiteral("network-wireless")});
    }
    if (wifiAvailable()) {
        if (!wifiEnabled()) {
            return firstThemeIcon({QStringLiteral("network-wireless-off"), QStringLiteral("network-wireless-disconnected"), QStringLiteral("network-offline")});
        }
        return firstThemeIcon({QStringLiteral("network-wireless-disconnected"), QStringLiteral("network-wireless-0"), QStringLiteral("network-offline")});
    }
    return firstThemeIcon({QStringLiteral("network-wired-disconnected"), QStringLiteral("network-disconnect"), QStringLiteral("network-offline")});
}

void NetworkController::setActive(bool active)
{
    if (m_active == active) {
        return;
    }
    m_active = active;
    if (active) {
        m_timer.setInterval(1000);
        m_listTimer.start();
        m_trafficClock.restart();
        m_wired = {};
        m_wifi = {};
        scan();
        refresh();
    } else {
        m_timer.setInterval(3000);
        m_listTimer.stop();
    }
    Q_EMIT activeChanged();
}

void NetworkController::connectToNetwork(const QString &ssid)
{
    const auto &list = m_networks->networks();
    const auto it = std::find_if(list.begin(), list.end(), [&](const auto &n) {
        return n.ssid == ssid;
    });
    if (!m_wlan || it == list.end() || it->profile.isEmpty()) {
        // New network: Windows asks for the password in its own flyout.
        QDesktopServices::openUrl(QUrl(QStringLiteral("ms-availablenetworks:")));
        return;
    }

    PWLAN_INTERFACE_INFO_LIST ifaces = nullptr;
    if (WlanEnumInterfaces(m_wlan, nullptr, &ifaces) != ERROR_SUCCESS || !ifaces) {
        return;
    }
    if (ifaces->dwNumberOfItems > 0) {
        const std::wstring profile = it->profile.toStdWString();
        WLAN_CONNECTION_PARAMETERS params{};
        params.wlanConnectionMode = wlan_connection_mode_profile;
        params.strProfile = profile.c_str();
        params.dot11BssType = dot11_BSS_type_any;
        const DWORD rc = WlanConnect(m_wlan, &ifaces->InterfaceInfo[0].InterfaceGuid, &params, nullptr);
        if (rc == ERROR_SUCCESS) {
            m_pendingSsid = ssid;
        } else {
            QDesktopServices::openUrl(QUrl(QStringLiteral("ms-availablenetworks:")));
        }
    }
    WlanFreeMemory(ifaces);
    m_kickTimer.start();
}

void NetworkController::disconnectWifi()
{
    if (!m_wlan) {
        return;
    }
    PWLAN_INTERFACE_INFO_LIST ifaces = nullptr;
    if (WlanEnumInterfaces(m_wlan, nullptr, &ifaces) != ERROR_SUCCESS || !ifaces) {
        return;
    }
    for (DWORD i = 0; i < ifaces->dwNumberOfItems; ++i) {
        if (ifaces->InterfaceInfo[i].isState != wlan_interface_state_disconnected) {
            WlanDisconnect(m_wlan, &ifaces->InterfaceInfo[i].InterfaceGuid, nullptr);
        }
    }
    WlanFreeMemory(ifaces);
    m_kickTimer.start();
}

void NetworkController::scan()
{
    if (!m_wlan) {
        return;
    }
    PWLAN_INTERFACE_INFO_LIST ifaces = nullptr;
    if (WlanEnumInterfaces(m_wlan, nullptr, &ifaces) != ERROR_SUCCESS || !ifaces) {
        return;
    }
    for (DWORD i = 0; i < ifaces->dwNumberOfItems; ++i) {
        WlanScan(m_wlan, &ifaces->InterfaceInfo[i].InterfaceGuid, nullptr, nullptr, nullptr);
    }
    WlanFreeMemory(ifaces);
}

QString NetworkController::formatSpeed(qint64 bytesPerSecond) const
{
    return KFormat().formatByteSize(static_cast<double>(bytesPerSecond));
}
