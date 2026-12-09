# Follow-up update scheduler

Desktop scheduling definitions for the background follow-up check. All three
call the existing headless entry point:

```
venera --headless updatesubscribe
```

| Platform | File | Install |
| --- | --- | --- |
| Windows | `windows_task_scheduler.xml` | `schtasks /Create /TN "Venera Follow Updates" /XML windows_task_scheduler.xml /F` |
| macOS | `macos_launchd.plist` | copy to `~/Library/LaunchAgents/io.github.venera.follow-updates.plist`, then `launchctl load` it |
| Linux | `linux_systemd_user.service` + `linux_systemd_user.timer` | copy both into `~/.config/systemd/user/`, then `systemctl --user enable --now linux_systemd_user.timer` |

Before installing, replace the executable path in each definition with the
absolute path of your venera binary.

The definitions are plain text on purpose:
`test/features/follow_updates/follow_updates_scheduler_test.dart` parses them
and asserts that each one runs the headless subscribe command.
