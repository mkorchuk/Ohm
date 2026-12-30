# 2. Safe PC shutdown: Tailscale and the Windows helper

When the PC is running, Ohm's **Shut Down PC** does three things:

1. It asks Windows to shut down normally.
2. It waits until the plug measures standby draw.
3. Only then does it switch the plug off.

To ask Windows, Ohm needs a small **Ohm Helper** service on the PC, and a private way to reach it from anywhere: [Tailscale](https://tailscale.com), free for personal use. Nothing is opened to the internet.

```
iPhone / Mac ──Tailscale (HTTPS)──▶ tailscale serve ──▶ Ohm Helper on 127.0.0.1:47123 ──▶ shutdown.exe /s /t 0
      └──────Tailscale (HTTPS)──▶ Home Assistant ──▶ plug (switched off only once the watts drop)
```

If anything fails (Tailscale is off, the token is wrong, an app blocks the shutdown, or 3 minutes pass), **the plug stays on**.

## 1. Tailscale on all three devices

If you followed [guide 1](01-mini-pc-home-assistant.md), the iPhone and the Mac already have it.

1. Create a Tailscale account and install it on the **PC**, the **iPhone** and the **Mac**. Sign in with the same account on all three.
2. **On the PC, let Tailscale run before anyone logs in.** Right-click the Tailscale tray icon → **Preferences** → turn on **Run unattended**. After the BIOS powers the PC on, it sits at the login screen, and Ohm still has to reach it there.
3. In the [Tailscale admin console](https://login.tailscale.com/admin/dns):
   - Make sure **MagicDNS** is on.
   - Under **HTTPS Certificates**, click **Enable HTTPS**.

   This gives the PC an address like `https://<pc-name>.<your-tailnet>.ts.net` with a real certificate.
4. Optional: in **Machines**, open the PC → **Disable key expiry**, so it doesn't drop off the tailnet after a few months.

## 2. BIOS: power on with the plug

So that switching the plug **on** in Ohm starts the PC:

1. Enter the BIOS/UEFI setup. It's usually **Del** or **F2** at boot.
2. Find **Restore on AC Power Loss** (also called *AC Back*, *After Power Failure* or *Power On after AC loss*). It's usually under *Power*, *Advanced* or *Chipset*.
3. Set it to **Power On**, then save and exit.

## 3. Install the helper

On the Mac, build the helper (needs the .NET 10 SDK: `brew install dotnet@10`):

```bash
WindowsHelper/scripts/publish.sh
```

This creates `WindowsHelper/publish/OhmHelper/` with `OhmHelper.Service.exe`, `OhmHelper.Tray.exe`, `install.ps1` and `uninstall.ps1`. Copy the folder to the PC.

On the PC, open **PowerShell as administrator** in that folder and install it in **dry-run mode** first. In dry run, shutdown requests are only logged:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -DryRun
```

The script:
- copies the programs to `C:\Program Files\Ohm Helper\`;
- writes `C:\ProgramData\Ohm\helper.json` with a new random token. Only SYSTEM, Administrators and you can read it;
- installs and starts the **Ohm Helper** Windows Service: automatic start, restarts on failure, listens on `127.0.0.1:47123` only;
- adds the Ω tray icon to your login;
- runs `tailscale serve --bg --https=443 http://127.0.0.1:47123`;
- prints the address and token.

Running `install.ps1` again updates the helper and keeps the token. Run it without `-DryRun` to turn real shutdowns on.

## 4. Pair Ohm

In Ohm, the plug must have **Powers a PC** turned on (plug screen → **Plug settings**).

- **iPhone:** double-click the Ω tray icon on the PC (or right-click → **Pair iPhone or Mac…**), point the iPhone Camera at the QR code, and open the link in Ohm. Pick the plug that powers the PC, then tap **Link**.
- **Mac:** in Ohm, open the plug → **Your PC**. Enter the address and token from the tray window, then click **Link PC**.

Helper links are stored in the Keychain with iCloud sync, so pairing one device usually covers the other.

**Moving the PC to another plug:** pair again and pick the new plug. A link made before Ohm used Home Assistant is offered on the new plug's **Your PC** screen; use it only if that plug now powers the same PC.

## 5. Test it

1. **Dry run:** with the PC on, tap the plug's power button in Ohm → **Shut Down PC**.
   - The helper logs the request: Event Viewer → Windows Logs → Application, source *Ohm Helper*.
   - Windows keeps running and the watts stay high.
   - After 3 minutes, Ohm reports that the helper is in dry-run mode. **The plug stays on.**
2. **Helper stopped:** run `Stop-Service OhmHelper` and try again. Ohm should fail at "Reach the PC", and the plug stays on. Then run `Start-Service OhmHelper`.
3. **For real:** run `install.ps1` again without `-DryRun`. Then **Shut Down PC**:
   - Windows shuts down cleanly.
   - The watts drop below 15 W.
   - Ohm switches the plug off, and Home Assistant shows it off.
4. **Power on:** switch the plug on in Ohm. The PC boots (step 2), and **Your PC** shows the PC as linked even before you log in.

## Troubleshooting

Tap **Details** on a warning in Ohm to see its technical cause.

- **"Can't reach your PC":**
  - Is Tailscale connected on this device and on the PC?
  - Is the service running? On the PC, run `Get-Service OhmHelper`.
  - Did `tailscale serve` work? On the PC, run `tailscale serve status`.
- **"Your PC needs to be linked again":** its token was rejected, so pair again. To make a new token, uninstall with `-RemoveConfig` and reinstall.
- **"Your PC is still on"** after a shutdown: an app with unsaved work is blocking the shutdown. Ohm never forces it, so deal with the PC, then try again.
- **Uninstall:** run `C:\Program Files\Ohm Helper\uninstall.ps1` as administrator. Add `-RemoveConfig` to delete the token too.

## Security notes

- The service only listens on `127.0.0.1`. Other devices reach it only through `tailscale serve`, so only devices on your tailnet can reach it.
- Every request needs the bearer token. The comparison is constant-time.
- The helper can only do two things: report its status and start a **normal** shutdown (`shutdown.exe /s /t 0`, never `/f`).
- The token and your tailnet address are private. Don't post them or commit them.
