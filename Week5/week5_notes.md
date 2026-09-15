# IT 123 – Week 5 Laboratory Notes
## System Initialization and Service Management

Aran Joshua P. Ofracio  
BSIT 4A  
September 15, 2026

---

## Part 1 – Exploring the Boot Process

### Step 1: Check current boot target
```
systemctl get-default
```
![Default boot target](images/01_boot_target_default.png)

I asked systemd which target it boots into by default and got `graphical.target` instead of the usual `multi-user.target` for a server install. It still runs fine without a desktop environment installed, because the target only decides which units come up, apart from any GUI showing on screen. Some package during setup likely pulled in graphical dependencies as a side effect.

### Step 2: List available targets
```
systemctl list-units --type=target
```
![Available targets](images/02_boot_targets_list.png)

Twenty-seven targets came back loaded and active, from basic system readiness up through network availability. Targets group units together rather than run as services themselves, bundling whatever needs to finish before a stage counts as complete. `multi-user.target` and `graphical.target` both show active because the graphical one sits on top of the multi-user one.

### Step 3: Switch to rescue mode
```
sudo systemctl isolate rescue.target
```
![Rescue mode entered](images/03_rescue_mode_entered.png)

`isolate` told systemd to drop everything outside the named target and bring the system down to that minimal state. Rescue mode strips it to a single-user maintenance shell, built for repair work when the normal boot chain breaks. My screen confirmed the switch and listed the maintenance options on hand.

### Step 4: Return to normal mode
```
systemctl isolate multi-user.target
```
![Back to normal login](images/04_multiuser_target_restored.png)

Isolating back into `multi-user.target` reversed the previous step and brought every torn-down service back online. I landed at the standard `ubuntu-server login:` prompt once the transition finished.

### Step 5: Log back in
![Logged back into the shell](images/05_relogin_after_target_switch.png)

I logged back in with `admin_aran` and dropped into a normal shell, ready for Part 2.

---

## Part 2 – Service Management

### Step 1: List running services
```
systemctl list-units --type=service --state=running
```
![Running services list](images/06_running_services_list.png)

Filtering by `--type=service --state=running` narrowed the output to nineteen active services. `ssh.service` covers remote access, `cron.service` covers scheduled jobs, and a cluster of `systemd-*` daemons handles networking and time sync in the background.

### Step 2: Check SSH service status
```
systemctl status ssh
```
![SSH status before changes](images/07_ssh_status_initial.png)

`systemctl status` gave a full snapshot of that one unit, confirming `ssh.service` was loaded, enabled, and running. Process ID, memory footprint, and the exact ports it listens on for IPv4 and IPv6 all showed up too.

### Step 3: Stop the SSH service
```
sudo systemctl stop ssh
```
![Stop command for SSH](images/08_ssh_stop_command.png)

`stop` shut the service down right away without touching its boot-time setting. Sudo prompted for a password because modifying running services needs elevated permissions.

### Step 4: Confirm SSH is inactive
```
systemctl status ssh
```
![SSH status after stop](images/09_ssh_status_inactive.png)

Status changed to `inactive (dead)`, timestamped to when it stopped. `systemctl` write commands don't confirm themselves on screen, so a follow-up check like this is worth the habit.

### Step 5: Start the SSH service again
```
sudo systemctl start ssh
```
![Start command for SSH](images/10_ssh_start_command.png)

`start` brought it back up from a stopped state. Sudo had already cached my credentials from the earlier stop, skipping the password prompt this time.

### Step 6: Confirm SSH is active
```
systemctl status ssh
```
![SSH status after start](images/11_ssh_status_active.png)

Status came back active under a fresh process ID, different from before the stop, confirming this was a new process and not a leftover.

### Step 7: Restart the SSH service
```
sudo systemctl restart ssh
```
![Restart command for SSH](images/12_ssh_restart_command.png)

`restart` combines stop and start into one call, handy after a config change instead of running both separately. It completed cleanly.

### Step 8: Enable SSH at boot
```
sudo systemctl enable ssh
```
![Enable command for SSH](images/13_ssh_enable_command.png)

`enable` covers boot-time behavior, separate from a service's current running state. Systemd creates symlinks under the target's `.wants` directory to make that stick, syncing the legacy SysV script alongside the native unit in the process.

### Step 9: Verify SSH is enabled
```
systemctl is-enabled ssh
```
![SSH confirmed enabled](images/14_ssh_is_enabled_true.png)

`is-enabled` gave a quick confirmation check and returned `enabled`, confirming the symlinks took hold.

### Step 10: Disable SSH at boot
```
sudo systemctl disable ssh
```
![Disable command for SSH](images/15_ssh_disable_command.png)

`disable` removed those same symlinks. SSH still runs and installs fine, it just won't launch on its own at startup anymore.

### Step 11: Verify SSH is disabled
```
systemctl is-enabled ssh
```
![SSH confirmed disabled](images/16_ssh_is_enabled_false.png)

Output flipped to `disabled`, matching the removed symlinks from the step before.

### Step 12: Re-enable SSH
```
sudo systemctl enable ssh
```
![SSH re-enabled to restore boot behavior](images/17_ssh_enable_restore.png)

I enabled it again to protect remote access on the next reboot before moving into Part 3.

---

## Part 3 – Troubleshooting Services

### Step 1: Simulate a failed service
```
sudo systemctl stop ssh
```
![SSH stopped to simulate failure](images/18_ssh_stop_part3.png)

Same stop command from Part 2, this time standing in for an unplanned outage to diagnose.

### Step 2: Check the service status
```
systemctl status ssh
```
![SSH inactive during simulated failure](images/19_ssh_status_inactive_part3.png)

Status confirmed `Active: inactive (dead)`, the line this exercise wants students to spot as the marker of a stopped service.

### Step 3: Check the logs
```
journalctl -u ssh --since "5 minutes ago"
```
![SSH journal logs](images/20_ssh_journalctl_logs.png)

`journalctl -u ssh` filtered the journal to that one unit, and `--since "5 minutes ago"` kept it to recent activity. Output laid out the shutdown sequence with timestamps, the stop signal first and the confirmed stop message last.

### Step 4: Fix by restarting
```
sudo systemctl start ssh
```
![SSH restarted to resolve the failure](images/21_ssh_start_part3_fix.png)

Cause traced back to a stopped service, not a crash or config issue, so starting it back up did the job.

### Step 5: Confirm the fix
```
systemctl status ssh
```
![SSH active again after the fix](images/22_ssh_status_active_part3.png)

Status returned to active under a new process ID, confirming the fix worked.

---

## Part 5 – Student Exercise

**Scenario:** apache2 must stay available after every boot, while vsftpd should stay off at boot but remain available to start manually when needed.

### Step 1: Update package lists
```
sudo apt update
```
![apt update output](images/23_apt_update.png)

`apt update` refreshed the local package index against the configured repositories, without installing anything on its own. It also flagged 86 packages with pending upgrades, unrelated to this exercise.

### Step 2: Install apache2 and vsftpd
```
sudo apt install apache2 vsftpd -y
```
![Package configuration prompt during install](images/24_apt_install_dialog.png)
![Install continuing after confirming the prompt](images/25_apt_install_continuing.png)

Installing both together let apt resolve their combined dependencies at once. Partway through, the installer paused to ask which running services to restart, because some shared libraries got updated along the way. I left the default checkboxes as they were and confirmed with `<Ok>`, and the install finished on its own from there.

### Step 3: Enable apache2 at boot
```
sudo systemctl enable apache2
```
![apache2 enable command](images/26_apache2_enable_command.png)

Same `enable` mechanism from earlier in the lab, this time on apache2, covering the first half of the scenario.

### Step 4: Disable vsftpd at boot
```
sudo systemctl disable vsftpd
```
![vsftpd disable command](images/27_vsftpd_disable_command.png)

Disabling vsftpd removed its boot symlink. It still starts manually anytime with `sudo systemctl start vsftpd`, covering the second half, FTP on demand instead of running nonstop.

### Step 5: Reboot and verify
```
sudo reboot
```
![Login prompt after reboot](images/28_post_reboot_login.png)

Rebooting is the true test for those enable/disable settings, confirming they hold up past a single command run. VM came back up cleanly and landed on the login screen once it finished.

```
systemctl is-enabled apache2
```
![apache2 confirmed enabled after reboot](images/29_apache2_is_enabled_true.png)

`enabled` came back after the reboot, confirming apache2 survives a restart and keeps launching on every boot going forward.

```
systemctl is-enabled vsftpd
```
![vsftpd confirmed disabled after reboot](images/30_vsftpd_is_enabled_false.png)

`disabled` came back too, confirming vsftpd stays off at boot while remaining available for a manual start whenever needed.

---

## Summary

Both services landed where the scenario called for. apache2 ran enabled after every boot, and vsftpd stayed installed and functional but off at boot. Runtime state (`start`, `stop`, `restart`) and boot-time state (`enable`, `disable`) turned out to be two separate settings that don't follow each other automatically, the core lesson this lab builds around. Part 3 added `journalctl` to the toolkit for confirming what a service did and when, useful once a failure shows up outside a controlled exercise.
