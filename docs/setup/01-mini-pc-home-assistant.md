# 1. Mini PC: Proxmox, Home Assistant and the Shelly plug

_Followed on the real hardware on 2026-12-30 (Proxmox VE 9.3, Home Assistant 2026.12.4, plug firmware 2.2.2) and corrected to match. The long-running checks in step 8 are still open. Background: the [plan to leave Tuya](../tuya-free-plan.md)._

The mini PC runs **Proxmox**, which holds separate virtual machines (VMs) and containers. **Home Assistant** is the first one, and other services can be added next to it later.

**Don't put the Windows PC on the new plug until step 8 passes.** Test with a lamp.

## Who does what

Once Proxmox is installed, Claude Code can do most of the server setup from the Mac over SSH ([how to allow it](#let-claude-code-connect-over-ssh)). The rest needs you, because it happens before SSH exists or involves your passwords.

| Step | Who |
|---|---|
| BIOS settings and installing Proxmox (steps 2 and 3) | You, with a monitor and keyboard |
| Allowing SSH access | You, once |
| Proxmox updates, repositories and the network chip fix | Claude |
| Creating the Home Assistant VM, autostart and start order | Claude |
| Creating your Home Assistant account and an access token | You |
| Tailscale in Home Assistant and on Proxmox | Claude, but you log in to Tailscale |
| Server status and dashboard in Home Assistant | Claude |
| Plugging in the Shelly, joining it to Wi-Fi and setting its password | You |
| Adding the plug to Home Assistant | You, because it needs the plug's password |
| Checks in step 8 | Claude. You pull the power and watch the lamp |
| Backups | Claude, but you log in to the backup service and keep the emergency kit |
| Other services later | Claude, each in its own container or VM |

You can also do every step yourself by following this guide.

## 1. When the mini PC arrives

It's a used **Dell OptiPlex 7060 Micro**: i5-8500T (6 cores), 16 GB RAM, 256 GB SSD, Wi-Fi, Windows 11 Pro. Check it while you can still return it:

| Check | Why |
|---|---|
| It's the **Micro** (about 18 × 18 × 4 cm) | The larger 7060 versions have different parts and use more power |
| A Dell power adapter is included, **90 W** if possible | 90 W is what this model uses with a 35 W processor. A review unit came with a 65 W one |
| **F2** opens the BIOS without a password | You need to change settings there |
| Windows starts and shows 16 GB of RAM and a 256 GB drive | Confirms the parts before Windows is erased |
| The SSD's health | Used drives can be worn out. Ours was: see below |

**Check the SSD's health** as soon as Proxmox runs, under the node's **Disks**, or over SSH with `smartctl -a /dev/nvme0`. Ours (an M.2 NVMe drive) reports **FAILED** with 137% of its rated life used, though with no data errors. It's only good enough for testing: replace it before relying on the server, and keep backups off the mini PC until then. The replacement is an M.2 2280 NVMe drive; the 2.5-inch bay is free for a second one.

You also need a USB stick, a network cable to the router, and a monitor and keyboard for the installation. The Wi-Fi card isn't used.

**Room for more:** 16 GB of RAM is enough for Home Assistant and several small services. The official maximum is 32 GB, in 2 slots.

## 2. BIOS

Copy anything you want to keep from Windows first: step 3 erases it.

Press **F2** at the Dell logo and set the options below. The names come from the OptiPlex 5050's manual, because the 7060's couldn't be read, so they may differ slightly.

- **AC Recovery** → **Power On** (Power Off is the default on the 5050), so it starts by itself after a power cut
- **Deep Sleep Control** → **Disabled**
- **Virtualization** and **VT for Direct I/O** → on
- **SATA Operation** → **AHCI**, or the installer may not see the drive
- Boot mode → **UEFI**. If the USB stick appears only under "Legacy" in the **F12** menu, set **Boot List Option** to **UEFI** and turn off **Enable Legacy Option ROMs**

Plug the mini PC into a normal wall socket, never a smart plug that Ohm controls.

## 3. Proxmox

1. Download **Proxmox VE** from [proxmox.com](https://www.proxmox.com/en/downloads) and write it to the USB stick (this erases the stick).
2. Connect the network cable, start the mini PC with **F12** and choose the stick under **UEFI**. Install with the wired port and a hostname such as `pve.home.arpa`. **This erases the selected drive, including Windows.**
3. Give it a fixed address outside your router's automatic range, or reserve one in the router.
4. On the Mac, open `https://<mini-pc-address>:8006` and log in as `root` with the realm **Linux PAM standard authentication**. The certificate warning and the "No valid subscription" message are expected.
5. In the node's **Updates → Repositories**, disable the enterprise repositories and add **No-Subscription**. Then install the updates.

**If the network drops** and the log shows `Detected Hardware Unit Hang`, it's a known problem with this Intel network chip. It hasn't happened here so far. Find the port's name with `ip link` (`nic0` on this machine), then run this on the mini PC:

```bash
ethtool -K nic0 tso off gso off
```

To keep it after a restart, add this line under `iface nic0` in `/etc/network/interfaces`:

```
post-up ethtool -K nic0 tso off gso off
```

### Let Claude Code connect over SSH

This uses an SSH key, so the Proxmox password is never shared. Run both commands on the Mac.

1. If the Mac has no SSH key yet, create one. If it says the file already exists, answer **n** and keep the old key.

   ```bash
   ssh-keygen -t ed25519
   ```

2. Copy it to the mini PC, using its real address. Type the Proxmox password yourself when asked.

   ```bash
   ssh-copy-id root@<mini-pc-address>
   ```

3. Tell Claude Code the address. The Mac must be able to reach the mini PC, so do this at home.

- **This gives full control of the server.** Claude should ask before anything that deletes data or could cut off the connection.
- **To remove access,** delete the key's line from `/root/.ssh/authorized_keys` on the mini PC.
- **Home Assistant's access token** goes in the git-ignored `Secrets.local.json` as `haToken`, never in chat or in a commit.

## 4. Home Assistant

These steps use the installer on the Mac. Claude Code created the same VM over SSH instead, from the official `haos_ova` image: UEFI without Secure Boot keys, 4 cores, 4 GB of fixed memory, a 64 GB disk, and the guest agent on.

1. On the Mac, run the **Home Assistant Installer** ([guide](https://www.home-assistant.io/installation/proxmox/)) and choose **Proxmox server**.
2. Enter the Proxmox address and login. Compare the certificate fingerprint it shows with the one in Proxmox under **System → Certificates**.
3. Use 4 GB of memory, a **64 GB** disk and the `vmbr0` network. Leave the rest of the SSD free for other services. With Proxmox's default layout on 256 GB, about 75 GB is left for them.
4. When it's done, open `http://<home-assistant-address>` (new installations use port 80, and the old `:8123` redirects there) and create your account. Reserve its address in the router. Set the correct **time zone**: daily totals depend on it.
5. In Proxmox, open the VM's **Options**. Check that **Start at boot** is on, and set **Start/Shutdown order** to 1.

Proxmox shows this VM's memory as almost full. That's normal: it counts Linux's file cache as used. The real numbers are in Home Assistant under **Settings → System → Hardware**.

## 5. Tailscale

1. In Home Assistant, install the **Tailscale** app and log in with the same account as your iPhone and Mac.
2. In Home Assistant, under **Settings → System → Network → HTTP server → Reverse proxy**, turn on **Trust X-Forwarded-For** and add `127.0.0.1` to the trusted proxies. Home Assistant restarts to apply it. Confirm the change within 5 minutes, or it's undone.
3. Set the app's `share_homeassistant` option to `serve`, then restart the app. Turn on its **Watchdog**. Don't use `funnel`: it opens Home Assistant to the whole internet.
4. In the [Tailscale admin console](https://login.tailscale.com/admin/machines), choose **Disable key expiry** for this machine. In **DNS**, turn on **MagicDNS** and **HTTPS Certificates**.
5. Open `https://<name>.<your-tailnet>.ts.net` on the iPhone with Wi-Fi off. It can take up to 10 minutes to work the first time.

### Tailscale on Proxmox (optional)

This is for managing the server away from home, even when Home Assistant is broken. Ohm doesn't need it. It's the one exception to installing nothing on Proxmox itself, and it has to be repeated if Proxmox is reinstalled.

1. Add Tailscale's [Debian repository](https://tailscale.com/kb/1626/install-debian-trixie) and install `tailscale`.
2. Log in. `--accept-dns=false` keeps the server using the router for DNS.

   ```bash
   tailscale up --accept-dns=false
   ```

3. Give the Proxmox page a private address with a valid certificate:

   ```bash
   tailscale serve --bg --https=443 https+insecure://localhost:8006
   ```

4. Disable key expiry for this machine too. Then open `https://<name>.<your-tailnet>.ts.net`, without `:8006`.

## 6. The Shelly plug

1. Plug it in with a **lamp**. Join the Wi-Fi network it creates, and open its page (usually `http://192.168.33.1`).
2. Connect it to your home Wi-Fi, then open its new address and set:
   - the latest stable firmware;
   - a password under **Authentication**. The access point password is a different one: it only protects the plug's own Wi-Fi network;
   - Shelly cloud **off**;
   - power-on state **restore last**;
   - your time zone.
3. In Home Assistant, open **Settings → Devices & services**. The plug should appear there. If not, choose **Add integration → Shelly** and enter its address. Then enter its password.
4. On the plug's page in Home Assistant, enable the **voltage** and **current** sensors. They're off by default.

Set the password before adding the plug. If you set or change it later, Home Assistant loses access until you enter it again on the **Shelly** card. To check that it's on, open the plug's address in a private browser window: it must ask for a password.

A small LED lamp can read 0 W. To check the power reading, use something that draws 20 W or more, but not the PC.

## 7. Backups

1. **Settings → System → Backups:** turn on automatic backups and save the **emergency kit** somewhere other than the mini PC. Backups can't be restored without it.
2. Add a location off the mini PC and **turn it on in the backup settings**; connecting it isn't enough. A copy on the same SSD doesn't help if the SSD dies.
   - **OneDrive** and **Dropbox** need only a normal login.
   - **Google Drive** (used here) needs your own [Google credentials](https://www.home-assistant.io/integrations/google_drive/). In Google's **Audience** settings, choose **Publish app**, or the login expires every 7 days.
3. Run a backup and check that it's listed for both locations. Google Drive keeps them in a folder called **Home Assistant**.

### Server status in Home Assistant

The **Proxmox VE** integration shows whether the server and each VM are running, plus processor, memory and storage use. It doesn't include the SSD's health.

1. In Proxmox, create the user `hass` in the realm **Proxmox VE authentication server**, with an API token. Give both the role **PVEAuditor** on `/`, which can only read.
2. In Home Assistant, add **Proxmox VE** with that token, and turn off certificate checking.
3. Build a dashboard from the readings. Ours is called **Server**.

## 8. Checks before the PC moves to the plug

Test `shelly.command` in Home Assistant's **Developer tools → Actions**. Choose the plug as the device, then try:

| Command | Params | Expect |
|---|---|---|
| `Switch.GetStatus` | `{"id": 0}` | Current `output` and `apower` |
| `Schedule.List` | none | The plug's schedules |
| `Schedule.Create` | see below | A new schedule; the lamp switches at that time |
| `Schedule.Delete` | `{"id": <id>}` | The schedule is gone |

This example switches the lamp off every day at 21:30:

```json
{
  "enable": true,
  "timespec": "0 30 21 * * *",
  "calls": [{ "method": "Switch.Set", "params": { "id": 0, "on": false } }]
}
```

Then work through the list, with the lamp on the plug:

- [x] The plug works in Home Assistant with its password on (firmware 2.2.2).
- [x] `shelly.command` returns fresh readings, and can add, list and delete a schedule.
- [x] `Switch.Set` with `toggle_after` switches the plug back by itself.
- [x] A schedule on the plug switches the lamp.
- [x] The power reading works with a load of about 20 W.
- [x] The mini PC starts by itself when it gets power, and Home Assistant with it.
- [ ] Pull the mini PC's power while it runs, and plug it back in. Proxmox, Home Assistant and both Tailscale connections return without help.
- [ ] A plug schedule runs with the mini PC off.
- [ ] A plug schedule runs with the internet off, and again after a power cut.
- [ ] The lamp stays on while the plug restarts and updates its firmware.
- [ ] Home Assistant opens on mobile data.
- [ ] Home Assistant opens at home with the internet off.
- [ ] After 7 days: no network drops, no gaps in the plug's power history.
- [ ] After 7 days: note the database size in **Settings → System → Repairs → System information**.

Once the size is known, history can be kept longer than the default 10 days. For 400 days, add this to `configuration.yaml` and restart:

```yaml
recorder:
  purge_keep_days: 400
```

## 9. Connect Ohm

1. In Home Assistant, open **Settings → People → Users** and add a user called **Ohm**, with **Administrator** on. Plug commands and statistics need it.
2. Log in as that user, open its profile → **Security**, and create a **long-lived access token**. It's shown only once.
3. In Ohm on the Mac, click **Set Up** and enter `https://<name>.<your-tailnet>.ts.net` and the token. Ohm tests them before saving. They're stored in the Keychain, and iCloud shares them with your other devices. On an iPhone without a Mac, tap **Set Up** → **Enter manually**.
4. Tap **+**, pick the plug, name it, and choose whether it powers a PC.

The device's Tailscale must be on whenever you use Ohm, also at home.

**More plugs:** either repeat step 6, or let Ohm do it: **+** → **Set up a new plug**. That uses Bluetooth, and works for 15 minutes after a factory-new plug gets power. A plug that was set up before needs a factory reset first: delete it in Home Assistant and in Ohm, unplug it, plug it back in, and within 60 seconds hold its button for a little over 10 seconds.

## Adding other services later

- Give each service its own container or VM in Proxmox. Don't install anything inside the Home Assistant VM or on Proxmox itself (Tailscale is the exception).
- Set a memory limit and a CPU limit, and a start order after Home Assistant.
- Proxmox needs about 2 GB of memory and Home Assistant 4 GB. The rest is free to use.
- Add a backup job under **Datacenter → Backup**, stored off the mini PC.
- For files or media, add a second drive in the 2.5-inch bay.

## Security notes

- Don't forward any router ports to Proxmox or Home Assistant. Tailscale is the only way in from outside.
- The Home Assistant address, access tokens and the plug's password are private. Don't commit them.
- Ohm needs an administrator's token. Give it its own Home Assistant user, so you can revoke it without affecting yours.
