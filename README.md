# Window Finder

A Spy++-style window inspector for Windows, written in PureBasic 6.x.

Drag the crosshair onto any window to see:

- handle, class and text (read across processes, with a timeout so hung apps can't freeze it)
- style and extended style, decoded into `WS_` / `WS_EX_` names
- control ID, parent, owner and top-level window, with buttons to jump to each
- window, visible-frame (DWM) and client rectangles in physical pixels
- process ID, exe path, thread ID
- visible / enabled / Unicode state, DPI and DPI awareness

The highlight is a click-through overlay window, so nothing is drawn on the target window and nothing flickers. Picking and highlighting are correct on mixed-DPI multi-monitor setups.

## Files

| File | Purpose |
|---|---|
| `WindowInfo.pbi` | Reusable module with no UI: find, inspect and highlight windows. Include it in your own projects. |
| `WindowFinder.pb` | The standalone tool built on that module. |

## Building

1. Open `WindowFinder.pb` in the PureBasic IDE (6.x, x64 or x86).
2. Compile. The compiler options (DPI aware, the `WindowFinder.ico` icon) are stored at the end of the source file, so the IDE picks them up automatically.

## Using the module

```purebasic
XIncludeFile "WindowInfo.pbi"

Define info.WindowInfo::Info
Define hWnd = WindowInfo::WindowUnderCursor()
If WindowInfo::GetInfo(hWnd, @info)
  Debug WindowInfo::InfoToText(@info)
  WindowInfo::HighlightWindow(hWnd)
EndIf
```

## Limitations

- Apps that draw their own controls (Chrome, Electron, WPF, UWP/WinUI and much of Office) appear as one large window. Seeing their individual controls needs UI Automation, which is planned.
- If the target runs elevated, run Window Finder as administrator to see every detail.

## License

MIT. See [LICENSE](LICENSE).
