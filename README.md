# Sit/Stand Reminder

[![CI status](https://ci.codeberg.org/api/badges/17672/status.svg?branch=main)](https://ci.codeberg.org/repos/17672)

A lightweight DankMaterialShell plugin that reminds you to alternate between sitting and standing. Posture changes come from your confirmations or a connected desk's height, with sitting as the fresh-day fallback; keyboard and mouse activity are never treated as posture detection.

The canonical repository is hosted on [Codeberg](https://codeberg.org/knappancash/SitStandReminder). The [GitHub repository](https://github.com/knappancash/SitStandReminder) is a mirror.

![Sit/Stand Reminder popout](sit-stand-reminder-preview.png)

## Features

- Configurable sitting and standing intervals
- Persistent transition notifications, with actions and one configurable snooze option when supported
- A distinct transition sound using DMS sound settings
- Idle-aware timer pausing
- Daily sitting and standing totals with week, month, and all-time history
- Automatic reminder cutoff after reaching the daily standing target
- Shared state across every bar and monitor
- Optional motorized desk support: desk height confirms your posture, and the plugin can raise or lower the desk for you when it is time to switch

## Installation

Install and enable **Sit/Stand Reminder** from the DMS Plugins page, then add its widget to DankBar or the Control Center.

For local development, link this checkout and rescan plugins:

```sh
mkdir -p ~/.config/dms/plugins
ln -s "$PWD" ~/.config/dms/plugins/sitStandReminder
dms ipc call plugin-scan scan
```

Plugin reloads keep the previously loaded `SitStandMath.js`; run `dms restart` after changing it.

Requires DMS 2.0 or newer and `notify-send` from `libnotify`.

## How to use it

1. Open the widget and confirm whether you are sitting or standing.
2. When a transition notification appears, change posture and confirm it from the notification or widget.
3. The notification stays visible until you confirm, snooze, or close it. Closing it leaves the transition overdue.
4. Select **Snooze for today** to silence reminders for the rest of the day while posture tracking continues. They resume automatically when the next statistics day starts, or earlier with **Resume today**.
5. Select **Pause for 1h** during a meeting or meal. Reminders stop and posture time is not counted; after an hour they resume where they stopped, with the interval extended by the pause. Selecting it again restarts the hour, and **Resume reminders** ends it early.
6. Pause reminders when you do not want them. Enabling them again resumes the same posture and interval where they stopped; after the configured staleness limit, it asks for your posture again.

On startup, today's saved posture is restored. If no posture has been recorded for the current day, the plugin starts with sitting.

The defaults are 30 minutes sitting, 15 minutes standing, and a 10-minute snooze. They are starting points rather than medical guidance; adjust them to what feels comfortable.

## Settings

The plugin settings let you change:

- Sitting, standing, and snooze durations
- Notification repeats and return grace period
- Idle detection and whether idle time counts toward today's totals
- The daily standing target
- When the next statistics day starts, up to 12 hours after midnight
- The desk connection, standing height, and automatic desk moves
- Session, daily-statistics, and full-state resets

## Desk integration

Desks running the [LoctekMotion_IoT](https://github.com/iMicknl/LoctekMotion_IoT) ESPHome firmware (Flexispot and other Loctek Motion desks) can be connected through Home Assistant. In the plugin settings, open **Desk** and enter:

- The Home Assistant URL, for example `http://homeassistant.local:8123`
- A long-lived access token from **Profile → Security** in Home Assistant
- The ESPHome device prefix used by its entities. For `sensor.office_desk_desk_height`, `button.office_desk_sit`, and `button.office_desk_stand`, enter `office_desk`.
- The height from which the desk counts as standing (95 cm by default)

The plugin then reads the desk height every few seconds while you are active. Moving the desk across the standing height confirms the new posture, whether you used the desk keypad or the plugin. A posture you confirm by hand stays until the desk moves again. Transition notifications and the widget offer **Raise desk** and **Lower desk**, which press the desk's Stand and Sit presets. If Home Assistant cannot be reached, the widget shows the problem and falls back to manual confirmation.

Turn on **Move desk automatically** in the widget or the Desk settings to have the plugin move the desk itself. When a transition is due, a notification warns you, and 15 seconds later the desk moves to its Stand or Sit preset. Snoozing postpones the move. Closing the notification does not cancel it. If you move the desk back, the plugin starts a new interval for that posture and moves the desk again when it ends. A move that fails is retried with each repeated reminder, up to the configured maximum.

The token is stored in the DMS plugin settings file.

## Optional IPC

These commands are useful for compositor keybindings:

```sh
dms ipc call sitStandReminder toggle
dms ipc call sitStandReminder enable
dms ipc call sitStandReminder disable
dms ipc call sitStandReminder pause 60
dms ipc call sitStandReminder sit
dms ipc call sitStandReminder stand
dms ipc call sitStandReminder snooze 10
dms ipc call sitStandReminder dismiss
dms ipc call sitStandReminder snoozeToday
dms ipc call sitStandReminder resumeToday
dms ipc call sitStandReminder toggleSnoozeToday
dms ipc call sitStandReminder remindNow
dms ipc call sitStandReminder reset
dms ipc call sitStandReminder raise
dms ipc call sitStandReminder lower
dms ipc call sitStandReminder enableAutoDesk
dms ipc call sitStandReminder disableAutoDesk
dms ipc call sitStandReminder toggleAutoDesk
dms ipc call sitStandReminder status
dms ipc call sitStandReminder history
```

`reset` restarts the current interval. `resetSession`, `resetToday`, and `resetAll` match the reset buttons in the plugin settings.

The popout shows today plus the tracked days of the past week by default; selecting the graph cycles through the past month and all time. Days without tracking are left out. `history` returns all completed days as JSON. Only daily totals are stored; there is no event or activity log.

Apart from the fresh-day sitting fallback, posture changes require explicit confirmation. Notification actions require support from the active notification server; the widget controls continue to work without them.
