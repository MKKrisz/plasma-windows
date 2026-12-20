/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/
#pragma once

#include <KIconLoader>

#include <QIcon>
#include <QStringList>

// First icon of the list that the current icon theme has. Icon names moved
// around between Breeze versions, so callers give KDE's current name first
// and older or more generic ones after it.
inline QString firstThemeIcon(const QStringList &candidates)
{
    // KIconLoader knows the Plasma icon theme even when Qt's own theme
    // lookup (QIcon::themeName) is not set up in this process.
    for (const QString &name : candidates) {
        if (!KIconLoader::global()->iconPath(name, KIconLoader::Panel, true).isEmpty() || QIcon::hasThemeIcon(name)) {
            return name;
        }
    }
    return candidates.isEmpty() ? QString() : candidates.constLast();
}
