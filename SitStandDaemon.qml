import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins
import "SitStandMath.js" as SitStandMath

PluginComponent {
    id: root

    readonly property int minute: 60000
    // Effectively all time, but bounded.
    readonly property int historyDays: 3650
    property bool initialized: false
    property bool remindersEnabled: true
    property string posture: "unknown"
    property double postureStartedAt: 0
    property double dueAt: 0
    property double pausedMillis: 0
    property string pendingTarget: ""
    property double snoozeUntil: 0
    property double lastNotificationAt: 0
    property int reminderCount: 0
    property string currentDate: ""
    property double todaySittingSeconds: 0
    property double todayStandingSeconds: 0
    property var dailyHistory: []
    property double lastStateUpdateAt: 0
    property bool isIdle: false
    property double idleStartedAt: 0
    property double graceUntil: 0
    property double disabledAt: 0
    property double pausedUntil: 0
    property double lastTickAt: 0
    property int appliedSittingMinutes: 30
    property int appliedStandingMinutes: 15
    property bool targetNotificationsSuppressed: false
    property string snoozedDate: ""

    property bool notifyAvailable: false
    property bool notificationActionsSupported: false
    property var notificationProcess: null
    property var queuedNotification: null
    property int notificationGeneration: 0

    readonly property bool configuredEnabled: pluginData.remindersEnabled ?? true
    readonly property int sittingMinutes: settingInt("sittingMinutes", 30, 1, 240)
    readonly property int standingMinutes: settingInt("standingMinutes", 15, 1, 120)
    readonly property int defaultSnoozeMinutes: settingInt("defaultSnoozeMinutes", 10, 1, 60)
    readonly property int dailyStandingTargetMinutes: settingInt("dailyStandingTargetMinutes", 120, 5, 480)
    readonly property int reminderRepeatMinutes: settingInt("reminderRepeatMinutes", 10, 1, 60)
    readonly property int maximumAutomaticRepeats: settingInt("maximumAutomaticRepeats", 3, 0, 10)
    readonly property int returnGraceSeconds: settingInt("returnGraceSeconds", 60, 0, 600)
    readonly property bool actionableNotifications: pluginData.actionableNotifications ?? true
    readonly property bool pauseWhileIdle: pluginData.pauseWhileIdle ?? true
    readonly property int idleThresholdSeconds: settingInt("idleThresholdSeconds", 300, 30, 3600)
    readonly property bool countIdleTime: pluginData.countIdleTime ?? false
    readonly property int stalenessHours: settingInt("stalenessHours", 12, 1, 48)
    readonly property int dayStartHour: settingInt("dayStartHour", 0, 0, 12)
    readonly property string deskUrl: String(pluginData.deskUrl ?? "").trim().replace(/\/+$/, "")
    readonly property string deskToken: String(pluginData.deskToken ?? "").trim()
    readonly property string deskDevice: String(pluginData.deskDevice ?? "").trim()
    readonly property int deskStandingHeight: settingInt("deskStandingHeight", 95, 60, 130)
    readonly property bool deskConfigured: deskUrl !== "" && deskToken !== "" && deskDevice !== ""
    readonly property bool deskAutoMove: pluginData.deskAutoMove ?? false
    readonly property int deskMoveWarningSeconds: 15
    property double deskMoveAt: 0
    property real deskHeight: 0
    property string deskPosture: ""
    property string deskError: ""
    property bool deskPolling: false

    function settingInt(key, fallback, minimum, maximum) {
        return Math.round(SitStandMath.clampNumber(pluginData[key], fallback, minimum, maximum));
    }

    function finite(value, fallback) {
        const number = Number(value);
        return Number.isFinite(number) ? number : fallback;
    }

    function validTarget(value) {
        return value === "sitting" || value === "standing" ? value : "";
    }

    function durationFor(postureName) {
        return (postureName === "sitting" ? sittingMinutes : standingMinutes) * minute;
    }

    function opposite(postureName) {
        return postureName === "sitting" ? "standing" : "sitting";
    }

    function standingTargetReached() {
        return SitStandMath.standingTargetReached(todayStandingSeconds, dailyStandingTargetMinutes * 60);
    }

    function updateTargetMode(now) {
        const reached = standingTargetReached();
        if (reached && !targetNotificationsSuppressed) {
            targetNotificationsSuppressed = true;
            clearPending();
        } else if (!reached && targetNotificationsSuppressed) {
            targetNotificationsSuppressed = false;
            if (posture !== "unknown") {
                postureStartedAt = now;
                pausedMillis = 0;
                dueAt = now + durationFor(posture);
                clearPending();
                graceUntil = 0;
            }
        }
        return reached;
    }

    function snoozedForToday() {
        return snoozedDate !== "" && snoozedDate === currentDate;
    }

    function restartInterval(now) {
        postureStartedAt = now;
        pausedMillis = 0;
        dueAt = now + durationFor(posture);
        clearPending();
        graceUntil = 0;
    }

    function tryInitialize() {
        if (initialized || !pluginService || !pluginId)
            return;

        const now = Date.now();
        const today = SitStandMath.dateKey(now, dayStartHour);
        dismissPluginNotifications();
        const saved = pluginService.loadPluginState(pluginId, "runtime", {});
        const state = saved && typeof saved === "object" ? saved : {};
        const savedUpdateAt = finite(state.lastStateUpdateAt, 0);
        const lastUpdateDate = savedUpdateAt > 0 ? SitStandMath.dateKey(savedUpdateAt, dayStartHour) : "";
        const hasTodayPosture = SitStandMath.hasCurrentDayPosture(state.currentDate, lastUpdateDate, today, state.posture);
        const hasTodayUnknown = SitStandMath.hasCurrentDayUnknown(state.currentDate, today, state.posture);
        remindersEnabled = configuredEnabled;
        posture = hasTodayPosture ? state.posture : (hasTodayUnknown || !remindersEnabled ? "unknown" : "sitting");
        postureStartedAt = finite(state.postureStartedAt, 0);
        dueAt = finite(state.dueAt, 0);
        pausedMillis = Math.max(0, finite(state.pausedMillis, 0));
        pendingTarget = validTarget(state.pendingTarget);
        snoozeUntil = finite(state.snoozeUntil, 0);
        lastNotificationAt = finite(state.lastNotificationAt, 0);
        if (pendingTarget)
            lastNotificationAt = 0;
        reminderCount = Math.max(0, Math.round(finite(state.reminderCount, 0)));
        currentDate = typeof state.currentDate === "string" ? state.currentDate : today;
        snoozedDate = typeof state.snoozedDate === "string" ? state.snoozedDate : "";
        todaySittingSeconds = Math.max(0, finite(state.todaySittingSeconds, 0));
        todayStandingSeconds = Math.max(0, finite(state.todayStandingSeconds, 0));
        dailyHistory = SitStandMath.normalizeHistory(state.dailyHistory ?? state.dailyHistoryJson, historyDays);
        restoreHistoryDay(currentDate);
        lastStateUpdateAt = finite(state.lastStateUpdateAt, now);
        const persistedUpdateAt = lastStateUpdateAt;
        disabledAt = finite(state.disabledAt, 0);
        pausedUntil = remindersEnabled ? 0 : finite(state.pausedUntil, 0);
        appliedSittingMinutes = Math.round(SitStandMath.clampNumber(state.appliedSittingMinutes, sittingMinutes, 1, 240));
        appliedStandingMinutes = Math.round(SitStandMath.clampNumber(state.appliedStandingMinutes, standingMinutes, 1, 120));

        if (!hasTodayPosture && !hasTodayUnknown) {
            postureStartedAt = posture === "unknown" ? 0 : now;
            dueAt = posture === "unknown" ? 0 : now + durationFor(posture);
            pausedMillis = 0;
            pendingTarget = "";
            snoozeUntil = 0;
            lastNotificationAt = 0;
            reminderCount = 0;
            lastStateUpdateAt = now;
        }

        const savedIdleStart = hasTodayPosture && state.isIdle ? finite(state.idleStartedAt, now) : 0;
        if (savedIdleStart > 0 && now > savedIdleStart && pauseDeadline(now - savedIdleStart)) {
            graceUntil = now + returnGraceSeconds * 1000;
            lastStateUpdateAt = now;
        }
        isIdle = false;
        idleStartedAt = 0;

        if (posture !== "unknown" && (postureStartedAt <= 0 || now - Math.max(persistedUpdateAt, postureStartedAt) > stalenessHours * 60 * minute))
            makeUnknown(now);
        else if (posture !== "unknown") {
            if (dueAt <= 0)
                dueAt = postureStartedAt + durationFor(posture) + pausedMillis;
            if (hasTodayPosture && !state.isIdle && now - persistedUpdateAt > idleThresholdSeconds * 1000 && pauseDeadline(now - persistedUpdateAt)) {
                // ponytail: a long offline gap is treated as away; add logind suspend signals only if that distinction matters.
                graceUntil = now + returnGraceSeconds * 1000;
                lastStateUpdateAt = now;
            }
        }

        initialized = true;
        lastTickAt = now;
        accountTo(now);
        if ((posture === "sitting" && appliedSittingMinutes !== sittingMinutes) || (posture === "standing" && appliedStandingMinutes !== standingMinutes)) {
            appliedSittingMinutes = sittingMinutes;
            appliedStandingMinutes = standingMinutes;
            recalculateDue();
        } else {
            appliedSittingMinutes = sittingMinutes;
            appliedStandingMinutes = standingMinutes;
            evaluate(now);
            publish(now);
        }
        persist();
    }

    function stateObject() {
        return {
            posture: posture,
            postureStartedAt: postureStartedAt,
            dueAt: dueAt,
            pausedMillis: pausedMillis,
            pendingTarget: pendingTarget,
            snoozeUntil: snoozeUntil,
            lastNotificationAt: lastNotificationAt,
            reminderCount: reminderCount,
            currentDate: currentDate,
            todaySittingSeconds: Math.floor(todaySittingSeconds),
            todayStandingSeconds: Math.floor(todayStandingSeconds),
            dailyHistory: dailyHistory,
            lastStateUpdateAt: lastStateUpdateAt,
            isIdle: isIdle,
            idleStartedAt: idleStartedAt,
            disabledAt: disabledAt,
            pausedUntil: pausedUntil,
            snoozedDate: snoozedDate,
            appliedSittingMinutes: appliedSittingMinutes,
            appliedStandingMinutes: appliedStandingMinutes
        };
    }

    function persist() {
        if (initialized && pluginService)
            pluginService.savePluginState(pluginId, "runtime", stateObject());
    }

    function addPostureSeconds(seconds) {
        if (posture === "sitting")
            todaySittingSeconds += seconds;
        else if (posture === "standing")
            todayStandingSeconds += seconds;
    }

    function archiveCurrentDay() {
        if (currentDate && todaySittingSeconds + todayStandingSeconds > 0)
            dailyHistory = SitStandMath.recordDay(dailyHistory, currentDate, todaySittingSeconds, todayStandingSeconds, historyDays);
    }

    function restoreHistoryDay(date) {
        const restored = SitStandMath.takeHistoryDay(dailyHistory, date);
        dailyHistory = restored.history;
        todaySittingSeconds += restored.sittingSeconds;
        todayStandingSeconds += restored.standingSeconds;
    }

    function accountTo(now) {
        if (!lastStateUpdateAt || lastStateUpdateAt > now)
            lastStateUpdateAt = now;

        const today = SitStandMath.dateKey(now, dayStartHour);
        let start = lastStateUpdateAt;
        const shouldCount = remindersEnabled && posture !== "unknown" && (!isIdle || countIdleTime);
        if (currentDate !== today) {
            const split = SitStandMath.splitAtDayBoundary(start, now, dayStartHour);
            if (shouldCount)
                addPostureSeconds(split.previousSeconds);
            archiveCurrentDay();
            currentDate = today;
            todaySittingSeconds = 0;
            todayStandingSeconds = 0;
            restoreHistoryDay(today);
            if (shouldCount)
                addPostureSeconds(split.currentSeconds);
            lastStateUpdateAt = now;
            persist();
            return;
        }

        if (shouldCount)
            addPostureSeconds(Math.max(0, now - start) / 1000);
        lastStateUpdateAt = now;
    }

    function pauseDeadline(duration) {
        duration = SitStandMath.pausableDuration(duration, remindersEnabled, posture);
        if (duration <= 0)
            return false;
        dueAt = SitStandMath.shiftTimestamp(dueAt, duration);
        pausedMillis += duration;
        snoozeUntil = SitStandMath.shiftTimestamp(snoozeUntil, duration);
        lastNotificationAt = SitStandMath.shiftTimestamp(lastNotificationAt, duration);
        graceUntil = SitStandMath.shiftTimestamp(graceUntil, duration);
        return true;
    }

    function handleIdleChanged(idle) {
        if (!initialized || idle === isIdle || (idle && !pauseWhileIdle))
            return;
        const now = Date.now();
        accountTo(now);
        if (idle) {
            isIdle = true;
            idleStartedAt = now;
            closeNotification();
        } else {
            const paused = SitStandMath.elapsedSince(idleStartedAt, now);
            isIdle = false;
            idleStartedAt = 0;
            if (SitStandMath.isStalePause(paused, stalenessHours))
                makeUnknown(now);
            else if (pauseDeadline(paused))
                graceUntil = now + returnGraceSeconds * 1000;
        }
        publish(now);
        persist();
    }

    function handleClockGap(now) {
        if (!lastTickAt)
            return;
        const gap = now - lastTickAt;
        if (gap < -5000) {
            postureStartedAt = SitStandMath.shiftClockTimestamp(postureStartedAt, gap);
            dueAt = SitStandMath.shiftClockTimestamp(dueAt, gap);
            snoozeUntil = SitStandMath.shiftClockTimestamp(snoozeUntil, gap);
            lastNotificationAt = SitStandMath.shiftClockTimestamp(lastNotificationAt, gap);
            graceUntil = SitStandMath.shiftClockTimestamp(graceUntil, gap);
            disabledAt = SitStandMath.shiftClockTimestamp(disabledAt, gap);
            idleStartedAt = SitStandMath.shiftClockTimestamp(idleStartedAt, gap);
            lastStateUpdateAt = now;
        } else if (gap > idleThresholdSeconds * 1000) {
            accountTo(lastTickAt);
            lastStateUpdateAt = now;
            accountTo(now);
            if (isIdle) {
                // The idle return applies the pause.
            } else if (SitStandMath.isStalePause(gap, stalenessHours)) {
                makeUnknown(now);
            } else {
                if (pauseDeadline(gap))
                    graceUntil = now + returnGraceSeconds * 1000;
                closeNotification();
            }
            persist();
        }
    }

    function evaluate(now) {
        if (!initialized || !remindersEnabled || posture === "unknown" || isIdle || now < graceUntil)
            return;
        if (snoozedDate) {
            if (snoozedDate === currentDate)
                return;
            // The day rolled over; start fresh instead of firing a long-overdue reminder.
            snoozedDate = "";
            restartInterval(now);
            persist();
        }
        if (updateTargetMode(now))
            return;

        if (!pendingTarget && now >= dueAt) {
            pendingTarget = opposite(posture);
            snoozeUntil = 0;
            reminderCount = 0;
            if (sendDeadlineNotification())
                lastNotificationAt = now;
            persist();
            return;
        }

        if (!pendingTarget)
            return;
        if (deskMoveAt > 0 && now >= deskMoveAt) {
            const late = now - deskMoveAt;
            deskMoveAt = 0;
            // A move delayed by idle, suspend, or disabling is dropped; the next reminder warns again.
            if (late < minute && deskAutoMove && deskHeight > 0)
                moveDesk(pendingTarget);
            return;
        }
        if (snoozeUntil > 0) {
            if (now < snoozeUntil)
                return;
            snoozeUntil = 0;
            if (sendDeadlineNotification())
                lastNotificationAt = now;
            persist();
            return;
        }
        if (SitStandMath.reminderRepeatDue(lastNotificationAt, now, reminderRepeatMinutes * minute, reminderCount, maximumAutomaticRepeats)) {
            const isRepeat = lastNotificationAt > 0;
            if (sendDeadlineNotification()) {
                if (isRepeat)
                    reminderCount++;
                lastNotificationAt = now;
                persist();
            }
        }
    }

    function confirmPosture(newPosture) {
        if (newPosture !== "sitting" && newPosture !== "standing")
            return "ERROR: posture must be sitting or standing";
        if (!remindersEnabled)
            return "ERROR: reminders are disabled";
        if (posture === newPosture)
            return "Already " + newPosture + "; interval unchanged";

        const now = Date.now();
        accountTo(now);
        posture = newPosture;
        postureStartedAt = now;
        pausedMillis = 0;
        dueAt = now + durationFor(posture);
        clearPending();
        graceUntil = 0;
        lastStateUpdateAt = now;
        publish(now);
        persist();
        return "Confirmed " + newPosture;
    }

    function clearPending() {
        closeNotification();
        deskMoveAt = 0;
        pendingTarget = "";
        snoozeUntil = 0;
        lastNotificationAt = 0;
        reminderCount = 0;
    }

    function makeUnknown(now) {
        closeNotification();
        posture = "unknown";
        deskMoveAt = 0;
        postureStartedAt = 0;
        dueAt = 0;
        pausedMillis = 0;
        pendingTarget = "";
        snoozeUntil = 0;
        lastNotificationAt = 0;
        reminderCount = 0;
        lastStateUpdateAt = now;
    }

    function snooze(minutesValue) {
        if (!remindersEnabled)
            return "ERROR: reminders are disabled";
        if (!pendingTarget)
            return "ERROR: no transition is pending";
        const minutes = Number(minutesValue);
        if (!Number.isInteger(minutes) || minutes < 1 || minutes > 60)
            return "ERROR: snooze must be a whole number from 1 to 60";
        const now = Date.now();
        closeNotification();
        deskMoveAt = 0;
        snoozeUntil = now + minutes * minute;
        lastNotificationAt = now;
        publish(now);
        persist();
        return "Snoozed for " + minutes + " minutes";
    }

    function snoozeToday() {
        if (!remindersEnabled)
            return "ERROR: reminders are disabled";
        const now = Date.now();
        accountTo(now);
        snoozedDate = currentDate;
        clearPending();
        publish(now);
        persist();
        return "Reminders snoozed for today";
    }

    function resumeToday() {
        if (!snoozedForToday())
            return "ERROR: reminders are not snoozed";
        const now = Date.now();
        accountTo(now);
        snoozedDate = "";
        if (posture !== "unknown")
            restartInterval(now);
        lastStateUpdateAt = now;
        publish(now);
        persist();
        return "Reminders resumed";
    }

    function dismiss() {
        if (!remindersEnabled)
            return "ERROR: reminders are disabled";
        if (!pendingTarget)
            return "ERROR: no transition is pending";
        closeNotification();
        lastNotificationAt = Date.now();
        publish(lastNotificationAt);
        persist();
        return "Dismissed; transition remains overdue";
    }

    function resetCurrentInterval() {
        if (!remindersEnabled)
            return "ERROR: reminders are disabled";
        if (posture === "unknown")
            return "ERROR: set current posture first";
        const now = Date.now();
        accountTo(now);
        postureStartedAt = now;
        pausedMillis = 0;
        dueAt = now + durationFor(posture);
        clearPending();
        lastStateUpdateAt = now;
        publish(now);
        persist();
        return "Current interval reset";
    }

    function resetToday() {
        const now = Date.now();
        accountTo(now);
        currentDate = SitStandMath.dateKey(now, dayStartHour);
        todaySittingSeconds = 0;
        todayStandingSeconds = 0;
        lastStateUpdateAt = now;
        publish(now);
        persist();
        return "Today's statistics reset";
    }

    function resetSession() {
        const now = Date.now();
        accountTo(now);
        makeUnknown(now);
        publish(now);
        persist();
        return "Session reset; set current posture";
    }

    function resetAll() {
        const now = Date.now();
        currentDate = SitStandMath.dateKey(now, dayStartHour);
        todaySittingSeconds = 0;
        todayStandingSeconds = 0;
        dailyHistory = [];
        snoozedDate = "";
        makeUnknown(now);
        pluginService.clearPluginState(pluginId);
        publish(now);
        persist();
        return "All runtime state reset";
    }

    function applyEnabled(value) {
        if (value === remindersEnabled)
            return;
        const now = Date.now();
        accountTo(now);
        if (!value) {
            if (isIdle) {
                pauseDeadline(SitStandMath.elapsedSince(idleStartedAt, now));
                isIdle = false;
                idleStartedAt = 0;
            }
            remindersEnabled = false;
            disabledAt = now;
            closeNotification();
        } else {
            const disabledDuration = SitStandMath.elapsedSince(disabledAt, now);
            const stalePosture = posture !== "unknown" && SitStandMath.isStalePause(disabledDuration, stalenessHours);
            remindersEnabled = true;
            pausedUntil = 0;
            // Let the next desk reading resync posture changed while disabled.
            deskPosture = "";
            if (stalePosture) {
                makeUnknown(now);
            } else if (posture === "unknown") {
                posture = "sitting";
                restartInterval(now);
            } else {
                pauseDeadline(disabledDuration);
            }
            disabledAt = 0;
        }
        lastStateUpdateAt = now;
        publish(now);
        persist();
    }

    function setEnabled(value) {
        // A manual change replaces any timed pause.
        pausedUntil = 0;
        applyEnabled(value);
        if (pluginService)
            pluginService.savePluginData(pluginId, "remindersEnabled", value);
        publish(Date.now());
        persist();
        return value ? "Reminders enabled; " + posture : "Reminders disabled";
    }

    function pauseFor(minutesValue) {
        const minutes = Number(minutesValue);
        if (!Number.isInteger(minutes) || minutes < 1 || minutes > 480)
            return "ERROR: pause must be a whole number of minutes from 1 to 480";
        if (!remindersEnabled && pausedUntil <= 0)
            return "ERROR: reminders are disabled";
        setEnabled(false);
        pausedUntil = Date.now() + minutes * minute;
        publish(Date.now());
        persist();
        return "Reminders paused for " + minutes + " minutes";
    }

    function resumeIfPauseExpired(now) {
        if (pausedUntil > 0 && now >= pausedUntil)
            setEnabled(true);
    }

    function recalculateDue() {
        if (!initialized || posture === "unknown")
            return;
        const now = Date.now();
        accountTo(now);
        if (updateTargetMode(now)) {
            publish(now);
            persist();
            return;
        }
        dueAt = postureStartedAt + durationFor(posture) + pausedMillis;
        if (pendingTarget && now < dueAt)
            clearPending();
        publish(now);
        persist();
    }

    function sendDeadlineNotification() {
        if (standingTargetReached())
            return false;
        const standing = pendingTarget === "standing";
        const movesDesk = deskHeight > 0;
        const autoMove = movesDesk && deskAutoMove;
        if (autoMove)
            deskMoveAt = Date.now() + deskMoveWarningSeconds * 1000;
        if (!notifyAvailable)
            return autoMove;
        if (SettingsData.soundsEnabled)
            AudioService.playCriticalNotificationSound();
        const action = movesDesk ? (standing ? "raise" : "lower") : (standing ? "stand" : "sit");
        const actionText = autoMove ? (standing ? "Raise now" : "Lower now") : (movesDesk ? (standing ? "Raise desk" : "Lower desk") : (standing ? "I'm standing" : "I'm sitting"));
        const title = autoMove ? (standing ? "Raising desk" : "Lowering desk") : (standing ? "Time to stand" : "Time to sit");
        const body = autoMove ? "The desk moves in " + deskMoveWarningSeconds + " seconds. Snooze to postpone." : "Confirm after changing posture or snooze. Closing this notification keeps the transition overdue.";
        if (!actionableNotifications || !notificationActionsSupported) {
            sendPassive(title, autoMove ? body : body + " Confirm your posture in the Sit/Stand widget.");
            return true;
        }
        replaceNotification({
            snoozeMinutes: defaultSnoozeMinutes,
            command: ["notify-send", "-a", "Sit/Stand Reminder", "-i", "material:desk", "-u", "normal", "-t", "0", "-h", "boolean:suppress-sound:true",
                      "--action=" + action + "=" + actionText,
                      "--action=snooze=Remind me in " + defaultSnoozeMinutes + " min",
                      title, body]
        });
        return true;
    }

    function sendPassive(title, body) {
        if (!notifyAvailable)
            return;
        dismissPluginNotifications();
        const command = ["notify-send", "-a", "Sit/Stand Reminder", "-i", "material:desk", "-u", "normal", "-t", "0", "-h", "boolean:suppress-sound:true"];
        command.push(title, body);
        Quickshell.execDetached(command);
    }

    function dismissPluginNotifications() {
        NotificationService.allWrappers.slice().forEach(wrapper => {
            if (wrapper && wrapper.appName === "Sit/Stand Reminder")
                NotificationService.dismissNotification(wrapper);
        });
    }

    function replaceNotification(specification) {
        notificationGeneration++;
        specification.token = notificationGeneration;
        queuedNotification = specification;
        dismissPluginNotifications();
        if (notificationProcess && notificationProcess.running)
            notificationProcess.signal(15);
        else
            startQueuedNotification();
    }

    function startQueuedNotification() {
        if (!queuedNotification)
            return;
        const specification = queuedNotification;
        queuedNotification = null;
        notificationProcess = notificationProcessComponent.createObject(root, {
            processToken: specification.token,
            notificationSnoozeMinutes: specification.snoozeMinutes ?? 0,
            command: specification.command
        });
        notificationProcess.running = true;
    }

    function closeNotification() {
        notificationGeneration++;
        queuedNotification = null;
        if (pendingTarget)
            lastNotificationAt = 0;
        dismissPluginNotifications();
        if (notificationProcess) {
            if (notificationProcess.running)
                notificationProcess.signal(15);
            else {
                notificationProcess.destroy();
                notificationProcess = null;
            }
        }
    }

    function notificationExited(process, output) {
        if (process !== notificationProcess) {
            process.destroy();
            return;
        }
        const valid = process.processToken === notificationGeneration;
        const snoozeMinutes = process.notificationSnoozeMinutes;
        notificationProcess = null;
        process.destroy();
        if (queuedNotification)
            startQueuedNotification();
        if (!valid)
            return;
        if (output === "stand")
            confirmPosture("standing");
        else if (output === "sit")
            confirmPosture("sitting");
        else if (output === "raise" || output === "lower") {
            // The desk height confirms the posture once it crosses the threshold.
            dismiss();
            deskMoveAt = 0;
            moveDesk(output === "raise" ? "standing" : "sitting");
        } else if (output === "snooze")
            snooze(snoozeMinutes);
        else
            dismiss();
    }

    function deskRequest(method, path, body, callback) {
        const request = new XMLHttpRequest();
        let settled = false;
        const finish = (text, status) => {
            if (!settled) {
                settled = true;
                callback(text, status);
            }
        };
        request.onreadystatechange = () => {
            if (request.readyState === XMLHttpRequest.DONE)
                finish(request.status >= 200 && request.status < 300 ? request.responseText : null, request.status);
        };
        request.ontimeout = () => finish(null, 0);
        if (!/^https?:\/\//i.test(deskUrl)) {
            finish(null, -1);
            return;
        }
        try {
            request.open(method, deskUrl + path);
            request.setRequestHeader("Authorization", "Bearer " + deskToken);
            request.setRequestHeader("Content-Type", "application/json");
            request.timeout = 5000;
            request.send(body ? JSON.stringify(body) : null);
        } catch (error) {
            finish(null, 0);
        }
    }

    function deskFailure(status) {
        if (status === -1)
            return "Home Assistant URL must start with http:// or https://";
        if (status === 401)
            return "Home Assistant rejected the token";
        if (status === 404)
            return "Desk entity not found";
        return status ? "Home Assistant error " + status : "Home Assistant unreachable";
    }

    function pollDesk() {
        if (deskPolling)
            return;
        deskPolling = true;
        deskRequest("GET", "/api/states/sensor." + deskDevice + "_desk_height", null, (text, status) => {
            deskPolling = false;
            if (!deskConfigured)
                return;
            let state = null;
            try {
                state = text === null ? null : JSON.parse(text).state;
            } catch (error) {}
            deskError = text === null ? deskFailure(status) : (Number(state) > 0 ? "" : "Desk unavailable");
            handleDeskHeight(state);
            publish(Date.now());
        });
    }

    function handleDeskHeight(value) {
        const height = Number(value);
        if (!(height > 0)) {
            deskHeight = 0;
            return;
        }
        deskHeight = height;
        const derived = height >= deskStandingHeight ? "standing" : "sitting";
        // Edge-triggered, so a manual confirmation is not undone by a desk that did not move.
        if (derived === deskPosture && posture !== "unknown")
            return;
        deskPosture = derived;
        if (remindersEnabled && posture !== derived)
            confirmPosture(derived);
    }

    function moveDesk(target) {
        if (target !== "sitting" && target !== "standing")
            return "ERROR: target must be sitting or standing";
        if (!deskConfigured)
            return "ERROR: desk is not configured";
        const entity = "button." + deskDevice + "_" + (target === "standing" ? "stand" : "sit");
        deskRequest("POST", "/api/services/button/press", { entity_id: entity }, (text, status) => {
            if (text !== null)
                return;
            deskError = deskFailure(status);
            publish(Date.now());
            sendPassive("Desk did not move", deskError + ".");
        });
        return "Moving desk to " + target;
    }

    function setDeskAutoMove(value) {
        if (pluginService)
            pluginService.savePluginData(pluginId, "deskAutoMove", value);
        return value ? "Desk moves automatically" : "Desk moves only on request";
    }

    function statusText(now) {
        if (!remindersEnabled)
            return pausedUntil > now ? "Paused · " + Math.ceil((pausedUntil - now) / minute) + "m" : "Disabled";
        if (posture === "unknown")
            return "Set current posture";
        if (snoozedForToday())
            return "Snoozed for today";
        if (isIdle)
            return "Paused while away";
        if (now < graceUntil)
            return "Resuming in " + Math.ceil((graceUntil - now) / 1000) + "s";
        if (standingTargetReached())
            return "Standing target reached";
        if (pendingTarget) {
            if (snoozeUntil > now)
                return "Snoozed " + Math.ceil((snoozeUntil - now) / minute) + "m";
            if (deskMoveAt > now)
                return (pendingTarget === "standing" ? "Raising" : "Lowering") + " desk in " + Math.ceil((deskMoveAt - now) / 1000) + "s";
            return (pendingTarget === "standing" ? "Stand" : "Sit") + " overdue";
        }
        return (posture === "sitting" ? "Sitting" : "Standing") + " · " + Math.max(0, Math.ceil((dueAt - now) / minute)) + "m";
    }

    function setGlobal(globalValue, value) {
        if (globalValue.value !== value)
            globalValue.set(value);
    }

    function publish(now) {
        const activePause = isIdle ? Math.max(0, now - idleStartedAt) : (!remindersEnabled && disabledAt ? Math.max(0, now - disabledAt) : 0);
        const elapsed = postureStartedAt > 0 ? Math.max(0, Math.floor((now - postureStartedAt - pausedMillis - activePause) / 1000)) : 0;
        setGlobal(globalEnabled, remindersEnabled);
        setGlobal(globalPausedUntil, pausedUntil);
        setGlobal(globalPosture, posture);
        setGlobal(globalRemainingSeconds, dueAt > 0 ? Math.ceil((dueAt - now) / 1000) : 0);
        setGlobal(globalPostureElapsedSeconds, elapsed);
        setGlobal(globalPendingTarget, pendingTarget);
        setGlobal(globalSnoozedToday, snoozedForToday());
        setGlobal(globalSnoozeUntil, snoozeUntil);
        setGlobal(globalIsIdle, isIdle);
        setGlobal(globalIsInReturnGrace, now < graceUntil);
        setGlobal(globalTodaySittingSeconds, Math.floor(todaySittingSeconds));
        setGlobal(globalTodayStandingSeconds, Math.floor(todayStandingSeconds));
        setGlobal(globalStandingTargetReached, standingTargetReached());
        setGlobal(globalDailyHistory, dailyHistory);
        setGlobal(globalCurrentDate, currentDate);
        setGlobal(globalDailyStandingTargetSeconds, dailyStandingTargetMinutes * 60);
        setGlobal(globalStatusText, statusText(now));
        setGlobal(globalDeskHeight, deskHeight);
        setGlobal(globalDeskError, deskConfigured ? deskError : "");
        setGlobal(globalDeskAutoMove, deskAutoMove);
    }

    onPluginServiceChanged: tryInitialize()
    onPluginIdChanged: tryInitialize()
    onConfiguredEnabledChanged: {
        if (initialized)
            applyEnabled(configuredEnabled);
    }
    onPauseWhileIdleChanged: {
        if (initialized && !pauseWhileIdle && isIdle)
            handleIdleChanged(false);
    }
    onSittingMinutesChanged: {
        if (initialized && appliedSittingMinutes !== sittingMinutes) {
            appliedSittingMinutes = sittingMinutes;
            if (posture === "sitting")
                recalculateDue();
            else
                persist();
        }
    }
    onStandingMinutesChanged: {
        if (initialized && appliedStandingMinutes !== standingMinutes) {
            appliedStandingMinutes = standingMinutes;
            if (posture === "standing")
                recalculateDue();
            else
                persist();
        }
    }
    onDeskConfiguredChanged: {
        if (!deskConfigured) {
            deskHeight = 0;
            deskPosture = "";
            deskError = "";
            if (initialized)
                publish(Date.now());
        }
    }
    onDeskAutoMoveChanged: {
        // Turning it on while a transition is overdue starts the countdown right away.
        if (initialized && deskAutoMove && pendingTarget)
            lastNotificationAt = 0;
        if (initialized)
            publish(Date.now());
    }
    onDailyStandingTargetMinutesChanged: {
        if (initialized) {
            const now = Date.now();
            accountTo(now);
            updateTargetMode(now);
            publish(now);
            persist();
        }
    }
    IdleMonitor {
        id: awayMonitor
        timeout: root.idleThresholdSeconds
        respectInhibitors: true
        enabled: root.initialized && root.remindersEnabled && root.pauseWhileIdle
        onIsIdleChanged: root.handleIdleChanged(isIdle)
    }

    Process {
        id: notificationSupportProbe
        command: ["notify-send", "--help"]
        running: true
        stdout: StdioCollector { id: notificationSupportOutput }
        onExited: exitCode => {
            root.notifyAvailable = exitCode === 0;
            root.notificationActionsSupported = root.notifyAvailable && notificationSupportOutput.text.indexOf("--action") !== -1;
            if (root.initialized)
                root.publish(Date.now());
        }
    }

    Component {
        id: notificationProcessComponent
        Process {
            id: actionProcess
            property int processToken: 0
            property int notificationSnoozeMinutes: 0
            stdout: StdioCollector { id: selectedAction }
            onExited: exitCode => root.notificationExited(actionProcess, selectedAction.text.trim())
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.initialized
        onTriggered: {
            const now = Date.now();
            root.handleClockGap(now);
            root.resumeIfPauseExpired(now);
            root.lastTickAt = now;
            root.accountTo(now);
            root.evaluate(now);
            root.publish(now);
        }
    }

    Timer {
        interval: 3000
        repeat: true
        triggeredOnStart: true
        running: root.initialized && root.deskConfigured && !root.isIdle
        onTriggered: root.pollDesk()
    }

    Timer {
        interval: 300000
        repeat: true
        running: root.initialized
        onTriggered: root.persist()
    }

    IpcHandler {
        target: "sitStandReminder"

        function status(): string { return root.statusText(Date.now()); }
        function history(): string {
            const now = Date.now();
            root.accountTo(now);
            root.publish(now);
            root.persist();
            return JSON.stringify(root.dailyHistory);
        }
        function enable(): string { return root.setEnabled(true); }
        function disable(): string { return root.setEnabled(false); }
        function toggle(): string { return root.setEnabled(!root.remindersEnabled); }
        function pause(minutes: string): string { return root.pauseFor(minutes); }
        function sit(): string { return root.confirmPosture("sitting"); }
        function stand(): string { return root.confirmPosture("standing"); }
        function snooze(minutes: string): string { return root.snooze(minutes); }
        function dismiss(): string { return root.dismiss(); }
        function snoozeToday(): string { return root.snoozeToday(); }
        function resumeToday(): string { return root.resumeToday(); }
        function toggleSnoozeToday(): string { return root.snoozedForToday() ? root.resumeToday() : root.snoozeToday(); }
        function reset(): string { return root.resetCurrentInterval(); }
        function raise(): string { return root.moveDesk("standing"); }
        function lower(): string { return root.moveDesk("sitting"); }
        function enableAutoDesk(): string { return root.setDeskAutoMove(true); }
        function disableAutoDesk(): string { return root.setDeskAutoMove(false); }
        function toggleAutoDesk(): string { return root.setDeskAutoMove(!root.deskAutoMove); }
        function remindNow(): string {
            if (!root.remindersEnabled || root.posture === "unknown")
                return "ERROR: enable reminders and set posture first";
            const now = Date.now();
            if (root.standingTargetReached())
                return "ERROR: standing target already reached";
            if (root.snoozedForToday())
                return "ERROR: reminders are snoozed for today";
            if (root.isIdle || now < root.graceUntil)
                return "ERROR: reminders are temporarily paused";
            root.clearPending();
            root.dueAt = now;
            root.evaluate(now);
            root.publish(now);
            return "Reminder requested";
        }
        function resetSession(): string { return root.resetSession(); }
        function resetToday(): string { return root.resetToday(); }
        function resetAll(): string { return root.resetAll(); }
    }

    PluginGlobalVar { id: globalEnabled; varName: "enabled"; defaultValue: true }
    PluginGlobalVar { id: globalPausedUntil; varName: "pausedUntil"; defaultValue: 0 }
    PluginGlobalVar { id: globalPosture; varName: "posture"; defaultValue: "unknown" }
    PluginGlobalVar { id: globalRemainingSeconds; varName: "remainingSeconds"; defaultValue: 0 }
    PluginGlobalVar { id: globalPostureElapsedSeconds; varName: "postureElapsedSeconds"; defaultValue: 0 }
    PluginGlobalVar { id: globalPendingTarget; varName: "pendingTarget"; defaultValue: "" }
    PluginGlobalVar { id: globalSnoozedToday; varName: "snoozedToday"; defaultValue: false }
    PluginGlobalVar { id: globalSnoozeUntil; varName: "snoozeUntil"; defaultValue: 0 }
    PluginGlobalVar { id: globalIsIdle; varName: "isIdle"; defaultValue: false }
    PluginGlobalVar { id: globalIsInReturnGrace; varName: "isInReturnGrace"; defaultValue: false }
    PluginGlobalVar { id: globalTodaySittingSeconds; varName: "todaySittingSeconds"; defaultValue: 0 }
    PluginGlobalVar { id: globalTodayStandingSeconds; varName: "todayStandingSeconds"; defaultValue: 0 }
    PluginGlobalVar { id: globalStandingTargetReached; varName: "standingTargetReached"; defaultValue: false }
    PluginGlobalVar { id: globalCurrentDate; varName: "currentDate"; defaultValue: "" }
    PluginGlobalVar { id: globalDailyHistory; varName: "dailyHistory"; defaultValue: [] }
    PluginGlobalVar { id: globalDailyStandingTargetSeconds; varName: "dailyStandingTargetSeconds"; defaultValue: 7200 }
    PluginGlobalVar { id: globalStatusText; varName: "statusText"; defaultValue: "Set current posture" }
    PluginGlobalVar { id: globalDeskHeight; varName: "deskHeight"; defaultValue: 0 }
    PluginGlobalVar { id: globalDeskError; varName: "deskError"; defaultValue: "" }
    PluginGlobalVar { id: globalDeskAutoMove; varName: "deskAutoMove"; defaultValue: false }

    Component.onDestruction: {
        if (initialized) {
            accountTo(Date.now());
            persist();
            // DMS debounces state writes; its timer may never fire during shutdown.
            if (pluginService && pluginService._flushDirtyStates)
                pluginService._flushDirtyStates();
        }
        closeNotification();
    }
}
