# Known Issues

## iOS 27 beta — placeholder Home Screen icon on direct (cabled) development installs

On iOS 27 beta devices, an app installed directly from Xcode (development-signed,
cabled install) may show the correct app icon for a moment and then revert to the
default iOS placeholder grid icon on the Home Screen.

This is **not a project/asset problem**. It was isolated on the `85Blends Internal`
build with the following tests:

- Reverts even when the Internal configuration uses the production `AppIcon` asset
  (rules out the icon asset).
- Reverts even with a brand-new, never-installed bundle ID
  (`com.e85blends.app.ios.internal2`) — rules out the bundle ID / device icon cache.
- Simulator builds render the icon correctly — rules out the asset catalog,
  `Contents.json`, build settings, and signing inputs.
- The only on-device success is the App Store build, whose icons are re-rendered
  server-side during App Store / TestFlight processing.

**Cause:** iOS 27 beta SpringBoard / IconServices handling of development-signed
direct installs. Apple's server-side icon re-rendering never runs for a cabled
Xcode install.

**Guidance:** Use **TestFlight or App Store distribution** for reliable on-device
app-icon validation. Do **not** regenerate app icon assets in response to this
placeholder unless it also reproduces in a TestFlight or App Store build.

## 2.4.2 — At the Pump keeps its sheet layout after unfolding (Duo)

On the foldable iPhone Duo, an At the Pump sheet **opened while folded** keeps its narrow, single-column layout
if the phone is then unfolded with the sheet still open. Close it and open it again while unfolded to get the
full-window, two-column layout. (A Pump opened while unfolded is already the full-window two-column cover, and a
full-window cover adapts live when folded or unfolded.)

This is the intended 2.4.2 behaviour, not a width or layout-state bug: the presentation style is chosen when the
Pump opens and held until it closes, so a fold or unfold can never recreate the Pump and lose what was entered.
Verified from the Internal build's diagnostics on the physical Duo (opened folded 382 pt -> sheet; opened unfolded
867 pt -> full-window).

**Future improvement (not in 2.4.2):** adapt the Pump automatically in both directions without dismissing it. Two
requirements: (1) full preservation of unsaved form state (vehicle, ethanol percentages, target, fuel quantities,
price/budget inputs, partial-fill settings, focus and scroll), and (2) the existing folded UX unchanged. The option
evaluated was presenting the Pump as the full-window cover at every width (the cover already adapts live), which
changes the folded presentation and so needs a product decision.

## 2.4.2 — Stations Classic on the unfolded Duo

A persistent-map-plus-station-carousel layout for unfolded Stations Classic was evaluated and deferred to a later
release (a new layout and interaction model, outside the 2.4.2 scope). See the 2.4.2 evaluation notes.

## 2.4.2 — Dark-mode muted text contrast

Fixed in 2.4.2: Dark-mode muted text on elevated cards was 4.42:1 and is now 4.7:1 (Light and OLED Dark already passed 4.5:1).

## 2.4.2 — Automated accessibility audit baseline
`EightyFiveBlendsUITests` (scheme "EightyFiveBlends Accessibility", not part of the regular regression scheme) runs Apple's accessibility audit over Calculator, Stations, Garage, Reminders and More at default and the largest accessibility text size, and in Light, Dark and OLED. It fails on any NEW finding. These existing findings were recorded, not fixed, because the 2.4.2 scope is frozen: fixed-size screen titles and a few headers that do not scale with Dynamic Type (More, Garage, E85 Stations, Reminders, Add Reminder, SERVICE TRACKING and two explanatory lines), clipped text at the largest size on "SETTINGS & SUPPORT" and the Stations map hint, the Apple Maps "Legal" link hit area (system view), and a few secondary-text contrast notes on Search, Trip Planner, Preferences, Find Nearby E85, Add Vehicle and Add Reminder labels. Revisit after 2.4.2 together with the VoiceOver and large-text device results. Also future polish: compact Stations button text wrapping.
