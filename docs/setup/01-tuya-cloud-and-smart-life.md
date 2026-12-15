# Ohm setup 01: Tuya Cloud project + linking Smart Life

_Last updated: 2026-12-11 · takes about 20–30 minutes_

This gives Ohm permission to control the plug through Tuya's cloud. You do it once.

**When you're done you'll have:**
- an **Access ID** and **Access Secret**: the app's "username and password" for Tuya's API
- your **data center** (API address)
- the plug's **Device ID**
- a confirmed test, in Tuya's web console, that the plug answers

> **Heads-up:** Tuya redesigns its console from time to time, so menu names may differ slightly from this guide. If something doesn't match, look for the closest equivalent or send me a screenshot.

---

## Before you start

- The plug is already working in the **Smart Life** app on your phone.
- Have your phone ready. You'll scan a QR code with Smart Life.
- **⚠️ The plug powers your PC.** Later steps include a test that switches the plug **off**. Do that test only when the PC is shut down, or plug a lamp into the plug instead.

---

## Step 1: Check your Smart Life region

Tuya keeps data in separate regions. Your developer project **must use the same region** as your Smart Life account, or your devices won't show up.

1. Open **Smart Life** → **Me** tab → ⚙️ **Settings** → **Account and Security** → **Region**.
2. Note the region and pick the matching data center:

| Smart Life region | Tuya data center | API address |
|---|---|---|
| Most of Europe (incl. Ukraine, Poland, Germany…) | **Central Europe** | `https://openapi.tuyaeu.com` |
| Some Western European countries | Western Europe | `https://openapi-weaz.tuyaeu.com` |
| USA / Americas | Western America | `https://openapi.tuyaus.com` |
| India | India | `https://openapi.tuyain.com` |
| China | China | `https://openapi.tuyacn.com` |

If you're not sure, choose **Central Europe**. If no devices appear in Step 6, add the next likely data center to the project and try again.

---

## Step 2: Create a Tuya developer account

1. Go to **https://platform.tuya.com** and click **Sign Up**.
2. Register with your email.
   - This is a **separate account** from your Smart Life login. Using the same email is fine.
   - If it asks about your account type, choose **Individual developer**.
3. Verify the email and log in.

---

## Step 3: Create a Cloud project

1. In the left menu, go to **Cloud** → **Development**, then click **Create Cloud Project**.
2. Fill in the form:
   - **Project Name:** `Ohm`
   - **Description:** anything, e.g. "Personal app for my smart plug"
   - **Industry:** `Smart Home`
   - **Development Method:** `Smart Home`

     ⚠️ **Not** "Custom". With Custom you can't link your Smart Life account in Step 5.
   - **Data Center:** the one from Step 1 (e.g. **Central Europe Data Center**). You may select more than one.
3. Click **Create**.

---

## Step 4: Authorize the API services

Right after you create the project, a **Configuration Wizard** shows the API services it will authorize.

1. Keep the defaults. Make sure these are included:
   - **IoT Core**
   - **Authorization Token Management**
   - **Smart Home Basic Service** (it may be named differently or be part of IoT Core in the current console)
2. Click **Authorize**.

You can add services later under the project's **Service API** tab → **Go to Authorize**. We may come back here for energy statistics (kWh history) if that API refuses access.

---

## Step 5: Copy your Access ID and Access Secret

1. Open the project (**Cloud** → **Development** → your project) and go to the **Overview** tab.
2. Under **Authorization Key** you'll see:
   - **Access ID / Client ID**
   - **Access Secret / Client Secret** (click the 👁 icon to reveal it)
3. Save both in your **password manager**.

🔒 **Treat the Access Secret like a password.**
- Don't commit it to git.
- Don't post it anywhere.
- Don't send it in chat.

When we build the app, you'll enter it in the app's Settings, and it's stored in the iOS/macOS Keychain.

---

## Step 6: Link your Smart Life account (QR code)

1. In your project, open the **Devices** tab → **Link App Account** (it may be labeled "Link Tuya App Account").
2. Click **Add App Account**. A QR code appears.
3. On your phone, open **Smart Life** → **Me** tab → tap the **scan icon** (top-right corner) → scan the QR code.
4. Confirm the login on your phone.
5. If the console asks for link settings:
   - **Link method:** **Automatic Link**
   - **Permissions:** **Read, Write and Manage**
6. Open **Devices** → **All Devices**. Your **Wi-Fi Smart Plug** should be listed.
7. Copy its **Device ID** (a long string like `bf1234abcd5678efgh`). The Device ID isn't secret, so you can share it with me.

> ⚠️ Link your account only through **Link App Account**. Don't add your Smart Life account under the project's **Users** tab.

---

## Step 7: Test the plug from the console

1. Go to **Cloud** → **API Explorer**. Check that the data center selected at the top matches yours.
2. Find the device-status call. It's usually under **Device Control** (or **Smart Home Device Management**) → **Get device status** / **Query device status**.
3. Paste your **Device ID** and click **Submit Request**.
4. The response should contain a list like this (the values will differ):

   ```json
   [
     { "code": "switch_1",    "value": true },
     { "code": "countdown_1", "value": 0 },
     { "code": "add_ele",     "value": 12 },
     { "code": "cur_current", "value": 380 },
     { "code": "cur_power",   "value": 812 },
     { "code": "cur_voltage", "value": 2301 }
   ]
   ```

   Here `cur_power: 812` means **81.2 W** (the unit is 0.1 W) and `cur_voltage: 2301` means **230.1 V**.
5. **Optional switch test** (⚠️ only with the PC shut down, or with a lamp plugged in):
   1. Find **Send commands** (**Device Control** → **Send command(s)**).
   2. Enter your Device ID and this body:

      ```json
      { "commands": [ { "code": "switch_1", "value": false } ] }
      ```

   3. Submit. The plug should click off, and Smart Life should show it as off.
   4. Send it again with `true` to switch the plug back on.

**If the codes look different** (e.g. only numbers like `"1"` or `"18"`, or no `switch_1`): the device is probably in a different instruction mode. Look in the project's device list for **Control Instruction Mode** and switch it to **DP Instruction**. Or send me the response and I'll map the codes.

---

## Step 8: Check the free trial (and how to extend it)

New projects get a **free IoT Core trial of about 1 month**. Without it, API calls stop working.

1. Go to **Cloud** → **Cloud Services** → **IoT Core** → **View Details**. You'll see the expiry date there.
2. Before it expires, click **Extend Trial Period** and fill in the short form:
   - Individual developer.
   - Fewer than 50 devices.
   - Purpose: e.g. "Ohm, a personal smart-home app for my own devices".
3. Approval usually takes a few hours to a day. People usually get **about 6 months**, and you can repeat this when it runs out.

📅 **Set a calendar reminder** a week before each expiry date.

**API calls are capped too.** The trial includes a *Cloud Develop Base Resource Trial* pack worth $0.20 a month. Calls are billed at $3.71 per million (`CLOUD_API_FOREIGN`), which is about 54,000 calls a month. When the pack is used up its status shows **Suspended**, and every device call fails with `28841004` until the monthly refresh. You can see usage under **IoT Core → View Details → Subscribed Resources**; expand the pack to see the billing rules.

Ohm keeps a budget for this. In Ohm's Settings → **Tuya API calls**, set **Resets on day** to the day of month in the pack's *Effective Date*. Each device using these keys gets its own share (27,000 by default), so the iPhone and Mac together stay within the pack.

---

## Troubleshooting

| Problem | Likely cause / fix |
|---|---|
| No devices after linking | Data center doesn't match your Smart Life region. Add the right data center in project settings (Overview → Edit) and re-link. |
| QR scan fails or the link errors out | Unlink the app account in **Devices → Link App Account** and link again. |
| `permission deny` in API Explorer | A service isn't authorized. Go to **Service API → Go to Authorize** and add it. |
| `token invalid` / all calls failing | The IoT Core trial expired. See Step 8. |
| `28841004` "IoT Core trial quota is exhausted" | The trial's API calls are used up for now. Tokens still work, but every device call fails. Extend the trial (Step 8) or wait for the quota to reset. |
| Status shows numeric codes only | Switch the instruction mode to **DP Instruction** (Step 7). |
| Plug is offline in the console | Check it's online in Smart Life first (2.4 GHz Wi-Fi only). |

---

## Report back

When you're done, send me:

- ✅ which **data center** you used
- ✅ the plug's **Device ID**
- ✅ the **status response** from Step 7 (just the JSON, which contains no secrets)
- ❌ **not** the Access Secret

Next, once Xcode is installed, we build `OhmKit` and the first screen.
