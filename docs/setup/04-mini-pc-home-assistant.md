# 4. Mini PC: Proxmox, Home Assistant and the Shelly plug

_Written 2026-12-23 from documentation. **Not tested on hardware yet**, so menu names may differ. This is phase 0 of the [plan to leave Tuya](../tuya-free-plan.md); Ohm can't use Home Assistant yet._

The mini PC runs **Proxmox**, which holds separate virtual machines (VMs) and containers. **Home Assistant** is the first one, and other services can be added next to it later.

**Keep the Windows PC on its old plug during all of this.** Test the new plug with a lamp.

## Who does what

Once Proxmox is installed, Claude Code can do most of the server setup from the Mac over SSH ([how to allow it](#let-claude-code-connect-over-ssh)). The rest needs you, because it happens before SSH exists or involves your passwords.

| Step | Who |
|---|---|
| BIOS settings and installing Proxmox (steps 2 and 3) | You, with a monitor and keyboard |
| Allowing SSH access | You, once |
| Proxmox updates, repositories and the network chip fix | Claude |
| Creating the Home Assistant VM, autostart and start order | Claude |
| Creating your Home Assistant account and an access token | You |
| Tailscale settings in Home Assistant | Claude, but you log in to Tailscale |
| Plugging in the Shelly, joining it to Wi-Fi and setting its password | You |
| Adding the plug to Home Assistant | Claude, but you enter the plug's password |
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
| Which kind of SSD it has: M.2 or 2.5-inch | The other slot is free for a second drive |

You also need a USB stick, a network cable to the router, and a monitor and keyboard for the installation. The Wi-Fi card isn't used.

**Room for more:** 16 GB of RAM is enough for Home Assistant and several small services. The official maximum is 32 GB, in 2 slots.

## 2. BIOS

Copy anything you want to keep from Windows first: step 3 erases it.

Press **F2** at the Dell logo and set the options below. The names come from the OptiPlex 5050's manual, because the 7060's couldn't be read, so they may differ slightly.

- **AC Recovery** → **Power On** (Power Off is the default on the 5050), so it starts by itself after a power cut
- **Deep Sleep Control** → **Disabled**
- **Virtualization** → on
- Boot mode → **UEFI**

Plug the mini PC into a normal wall socket, never a smart plug that Ohm controls.

## 3. Proxmox

1. Download **Proxmox VE** from [proxmox.com](https://www.proxmox.com/en/downloads) and write it to the USB stick (this erases the stick).
2. Start the mini PC from the stick and install. **This erases the selected drive, including Windows.**
3. Give it a fixed address outside your router's automatic range, or reserve one in the router.
4. On the Mac, open `https://<mini-pc-address>:8006` and log in as `root`. The certificate warning is expected.
5. In the node's **Updates → Repositories**, disable the enterprise repositories and add **No-Subscription**. Then install the updates.

**If the network drops** and the log shows `Detected Hardware Unit Hang`, it's a known problem with this Intel network chip. Find the port's name with `ip link` (for example `eno1`), then run this on the mini PC:

```bash
ethtool -K eno1 tso off gso off
```

To keep it after a restart, add this line under `iface eno1` in `/etc/network/interfaces`:

```
post-up ethtool -K eno1 tso off gso off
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

These steps use the installer on the Mac. Claude Code can create the same VM over SSH instead.

1. On the Mac, run the **Home Assistant Installer** ([guide](https://www.home-assistant.io/installation/proxmox/)) and choose **Proxmox server**.
2. Enter the Proxmox address and login. Compare the certificate fingerprint it shows with the one in Proxmox under **System → Certificates**.
3. Use 4 GB of memory, a **64 GB** disk and the `vmbr0` network. Leave the rest of the SSD free for other services. With Proxmox's default layout on 256 GB, expect roughly 90 GB for them.
4. When it's done, open the address the installer shows and create your account. Set the correct **time zone**: daily totals depend on it.
5. In Proxmox, open the VM's **Options**. Check that **Start at boot** is on, and set **Start/Shutdown order** to 1.

## 5. Tailscale

1. In Home Assistant, install the **Tailscale** app and log in with the account the PC helper already uses.
2. In Home Assistant's network settings, under **HTTP server**, turn on **Trust X-Forwarded-For** and add `127.0.0.1` to the trusted proxies. Restart Home Assistant.
3. Set the app's `share_homeassistant` option to `serve`, then restart the app. Don't use `funnel`: it opens Home Assistant to the whole internet.
4. In the [Tailscale admin console](https://login.tailscale.com/admin/machines), choose **Disable key expiry** for this machine. MagicDNS and HTTPS are already on from [guide 3](03-pc-helper-and-tailscale.md).
5. Open `https://<name>.<your-tailnet>.ts.net` on the iPhone with Wi-Fi off. It can take up to 10 minutes to work the first time.

## 6. The Shelly plug

1. Plug it in with a **lamp**. Join the Wi-Fi network it creates, and open its page (usually `http://192.168.33.1`).
2. Connect it to your home Wi-Fi, then open its new address and set:
   - the latest stable firmware;
   - a password;
   - Shelly cloud **off**;
   - power-on state **restore last**;
   - your time zone.
3. In Home Assistant, open **Settings → Devices & services**. The plug should appear there. If not, choose **Add integration → Shelly** and enter its address. Then enter its password.
4. On the plug's page in Home Assistant, enable the **voltage** and **current** sensors. They're off by default.

If the plug and Home Assistant disagree about the password, update both, set the password again on the plug, and enter it again in Home Assistant.

## 7. Backups

1. **Settings → System → Backups:** turn on automatic backups and save the **emergency kit** somewhere other than the mini PC. Backups can't be restored without it.
2. Add a second location off the mini PC, such as Google Drive, OneDrive or a NAS. A copy on the same SSD doesn't help if the SSD dies.

## 8. Checks before any app work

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

- [ ] Pull the mini PC's power and plug it back in. Proxmox, Home Assistant and Tailscale return without help.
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

## Adding other services later

- Give each service its own container or VM in Proxmox. Don't install anything inside the Home Assistant VM or on Proxmox itself.
- Set a memory limit and a CPU limit, and a start order after Home Assistant.
- Proxmox needs about 2 GB of memory and Home Assistant 4 GB. The rest is free to use.
- Add a backup job under **Datacenter → Backup**, stored off the mini PC.
- For files or media, add a second drive in the 2.5-inch bay or the M.2 slot, whichever is free.

## Security notes

- Don't forward any router ports to Proxmox or Home Assistant. Tailscale is the only way in from outside.
- The Home Assistant address, access tokens and the plug's password are private. Don't commit them.
- When Ohm supports Home Assistant, it will need an administrator token. It will get its own Home Assistant user, so it can be revoked without affecting yours.
