/*
    SPDX-FileCopyrightText: 2026 Plasma Windows contributors
    SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
*/

#pragma once

#include <QString>

// Appends to %LOCALAPPDATA%\plasma-win-session\trayhost.log.
void logLine(const QString &line);
