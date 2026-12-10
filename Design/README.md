# Nexus iOS — Design reference

Exported from the Claude design canvas **"Nexus iOS — Native Light & Dark"**
(single 5-tab bar: Home · Workday · Tasks · Tickets · More).

## What's here

| Path | What it is |
|---|---|
| `Screens/Light/*.png` | Every screen at 390×844 @2x, light mode |
| `Screens/Dark/*.png` | The same screens in dark mode |
| `DesignTokens.swift` | Colours (light/dark aware), radii, spacing, type scale, `nxGlass()` and `nxCard()` modifiers — drop into the Xcode target |
| `Source/` | The canvas source files (`.dc.html`) and `canvas.json`, in case you want to re-open or edit the design |

## Navigation model

- One `TabView` with five tabs. On iOS 26 the system tab bar already renders as a floating Liquid Glass pill; on iOS 18 use `.toolbar(.hidden, for: .tabBar)` and draw the bar with `nxGlass()`.
- Tasks and Tickets have a round green Create button beside the bar.
- Team and Help Center are pushed from More (back arrow, not tabs).
- Sub-sections inside a module use pill chips under the title (e.g. Today · Time Sheet · Time Off · Documents).

## Design rules

- Ground is pure white (light) / pure black (dark). Cards are `#F5F5F7` / `#1C1C1E` with 18pt continuous corners, **no border, no shadow**.
- Glass is used only for the tab bar, the Create button and sheets — never for cards.
- Colour lives in tinted icon tiles (background + foreground pairs in the tokens), not in borders.
- Brand green `#2D6B3F` is the only interactive tint; it brightens to `#3F9A5A` in dark.
- Priority/status is shown by a small colour dot or ring, with the text carrying the meaning.
- Large titles 30pt heavy; body 16pt; meta 13pt; tab labels 10pt.
- Scroll content gets ~120pt bottom padding so it slides under the glass bar.

## Using with Claude in Xcode / Claude Code

1. Add `DesignTokens.swift` to the app target.
2. Open the project folder in Claude Code and point it at this folder:
   > "Build `WorkdayView` to match `Design/Screens/Light/Workday.png` (dark: `Design/Screens/Dark/Workday.png`) using the tokens and modifiers in `DesignTokens.swift`. Data from a `WorkdayViewModel` with mock values."
3. One screen per prompt; screenshot the simulator and paste it back when something drifts.
