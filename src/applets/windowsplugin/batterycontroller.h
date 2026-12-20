/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <QObject>
#include <QString>
#include <QTimer>
#include <qqmlregistration.h>

/*
 * Battery state and Windows power mode.
 *
 * Battery: GetSystemPowerStatus (level, AC, battery saver, time left) plus
 * CallNtPowerInformation(SystemBatteryState) for the charge rate, which
 * gives "time until full". Polled every 5 s.
 *
 * Power mode: the Settings > Power "Power mode" slider is an overlay on the
 * Balanced plan, read and set through powrprof.dll's
 * PowerGetEffectiveOverlayScheme / PowerSetActiveOverlayScheme (exported but
 * undocumented, resolved at run time; hidden when they are missing).
 */
class BatteryController : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool hasBattery READ hasBattery NOTIFY stateChanged)
    Q_PROPERTY(int percent READ percent NOTIFY stateChanged)
    Q_PROPERTY(bool pluggedIn READ pluggedIn NOTIFY stateChanged)
    Q_PROPERTY(bool charging READ charging NOTIFY stateChanged)
    Q_PROPERTY(int remainingMinutes READ remainingMinutes NOTIFY stateChanged)
    Q_PROPERTY(bool batterySaver READ batterySaver NOTIFY stateChanged)
    Q_PROPERTY(ChargeState chargeState READ chargeState NOTIFY stateChanged)
    // Full charge capacity / design capacity in percent, -1 = unknown.
    Q_PROPERTY(int healthPercent READ healthPercent NOTIFY healthChanged)
    // "Manually block sleep and screen locking" (SetThreadExecutionState).
    Q_PROPERTY(bool sleepInhibited READ sleepInhibited WRITE setSleepInhibited NOTIFY sleepInhibitedChanged)
    Q_PROPERTY(QString iconName READ iconName NOTIFY stateChanged)
    Q_PROPERTY(bool powerModeAvailable READ powerModeAvailable NOTIFY powerModeChanged)
    Q_PROPERTY(int powerMode READ powerMode WRITE setPowerMode NOTIFY powerModeChanged)

public:
    enum PowerMode {
        UnknownMode = -1,
        Efficiency = 0,
        Balanced = 1,
        Performance = 2,
    };
    Q_ENUM(PowerMode)

    // Same values as powerdevil's BatteryControlModel::ChargeState.
    enum ChargeState {
        NoCharge = 0,
        Charging = 1,
        Discharging = 2,
        FullyCharged = 3,
    };
    Q_ENUM(ChargeState)

    explicit BatteryController(QObject *parent = nullptr);

    bool hasBattery() const;
    int percent() const;
    bool pluggedIn() const;
    bool charging() const;
    int remainingMinutes() const; // to empty on battery, to full while charging; -1 = unknown
    bool batterySaver() const;
    ChargeState chargeState() const;
    int healthPercent() const;
    bool sleepInhibited() const;
    void setSleepInhibited(bool inhibited);
    QString iconName() const;
    bool powerModeAvailable() const;
    int powerMode() const;
    void setPowerMode(int mode);

    Q_INVOKABLE void refresh();

Q_SIGNALS:
    void stateChanged();
    void powerModeChanged();
    void healthChanged();
    void sleepInhibitedChanged();

private:
    void refreshPowerMode();
    void refreshHealth();

    QTimer m_timer;
    bool m_hasBattery = false;
    int m_percent = -1;
    bool m_pluggedIn = true;
    bool m_charging = false;
    int m_remainingMinutes = -1;
    bool m_batterySaver = false;
    ChargeState m_chargeState = NoCharge;
    int m_healthPercent = -1;
    int m_ticks = 0;
    bool m_sleepInhibited = false;
    bool m_powerModeAvailable = false;
    int m_powerMode = UnknownMode;
};
