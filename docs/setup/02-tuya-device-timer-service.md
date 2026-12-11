# 2. Turn on Tuya's Device Timer API (for schedules)

Ohm's **Schedules** screen stores on/off times as Tuya *cloud timers*. Tuya runs them, so they fire even when your phone and Mac are off. They use Tuya's [Device Timer API](https://developer.tuya.com/en/docs/cloud/device-timer?id=Kconlsdnhs0u3) (`/v2.0/cloud/timer/device/...`). That API is a separate service, and the project from [step 1](01-tuya-cloud-and-smart-life.md) doesn't include it by default.

Until you add it, Ohm's Schedules screen says "One more Tuya service needed". Tuya's error for this is `28841101 No permissions. This API is not subscribed.`

The **countdown timer** ("turn off in 1 hr") doesn't need this. It uses the plug's own `countdown_1` data point through the commands API you already have.

## Steps

1. Sign in at [platform.tuya.com](https://platform.tuya.com) and open **Cloud → Development**, then your Ohm project.
2. Open the **Service API** tab and click **Go to Authorize**.
3. Find the device timer service and subscribe to it (the free trial is fine for personal use). Tuya's docs list it as **Device Timer**, under *Advanced Device Services* / *Premium Device Services*. The exact label in the console may differ. Look for "timer" in the service list.
4. Authorize it for your project if the console asks you to.
5. In Ohm, open the plug → **Schedules** and pull down to refresh. You should see an empty list and an "Add a schedule" button.

To check without the app, run from `OhmKit/`:

```bash
OHM_LIVE=1 swift test --filter "LiveTuyaTests/listsTimers"
```

It only *lists* timers; it never changes them.

## If it still says "not subscribed"

- **`28841105` "Project is not authorized to use this API":** the service is subscribed but not linked to this project. Authorize it for the project on the service's page.
- **Can't find a timer service:** the timer API may not be available for your data center or plan. Tuya support can tell you; quote the path `/v2.0/cloud/timer/device/{device_id}` and the error code.

## Notes

- Timers Ohm creates are named "Ohm: on" / "Ohm: off" and contain only a `switch_1` command.
- Timers made elsewhere (for example in Smart Life) that do anything else are left alone, and Ohm counts them on the Schedules screen instead.
- Whether Smart Life shows timers made through the cloud API isn't documented. Check in the Smart Life app after adding one.
