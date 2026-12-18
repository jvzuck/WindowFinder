; =============================================================================
;  Window Finder
;  A Spy++-style window inspector written in PureBasic 6.x (Windows).
;
;  Drag the crosshair onto any window to see its handle, class, text,
;  styles, geometry, parent/owner, process and DPI details.
;  Esc while dragging cancels.
;
;  Compiler options: enable "DPI aware executable" for a crisp UI.
;  (Picking and highlighting are DPI-correct either way.)
; =============================================================================

EnableExplicit

CompilerIf #PB_Compiler_OS <> #PB_OS_Windows
  CompilerError "Window Finder is Windows-only"
CompilerEndIf

XIncludeFile "WindowInfo.pbi"

#AppName = "Window Finder"

Enumeration Windows
  #WinMain
EndEnumeration

Enumeration Gadgets
  #Finder
  #Hint
  #BtnParent
  #BtnOwner
  #BtnTopLevel
  #BtnFlash
  #BtnRefresh
  #BtnCopy
  #ChkOnTop
  #Details
EndEnumeration

Enumeration Fonts
  #FontMono
EndEnumeration

#TimerPick  = 1
#TimerFlash = 2

Global gPicking.i, gCurrent.i, gBeforePick.i, gHighlighted.i
Global gPickKey.i = #VK_LBUTTON
Global gOwnPid.l = GetCurrentProcessId_()
Global gInfo.WindowInfo::Info

; -----------------------------------------------------------------------------

Procedure DrawFinder(Picking.i)
  Protected w, h, cx, cy, r, ink = RGB(0, 0, 0)
  If StartDrawing(CanvasOutput(#Finder))
    w = OutputWidth() : h = OutputHeight()
    DrawingMode(#PB_2DDrawing_Default)
    Box(0, 0, w, h, GetSysColor_(#COLOR_WINDOW))
    If Not Picking     ; like Spy++, the crosshair "leaves" the box while dragging
      cx = w / 2 : cy = h / 2 : r = w / 3
      DrawingMode(#PB_2DDrawing_Outlined)
      Circle(cx, cy, r, ink)
      Circle(cx, cy, r - 1, ink)
      DrawingMode(#PB_2DDrawing_Default)
      LineXY(cx, cy - r - r / 3, cx, cy + r + r / 3, ink)
      LineXY(cx - r - r / 3, cy, cx + r + r / 3, cy, ink)
      Circle(cx, cy, 2, RGB(220, 0, 0))
    EndIf
    DrawingMode(#PB_2DDrawing_Outlined)
    Box(0, 0, w, h, RGB(160, 160, 160))
    StopDrawing()
  EndIf
EndProcedure

Procedure ShowCurrent()
  If gCurrent And WindowInfo::GetInfo(gCurrent, @gInfo)
    SetGadgetText(#Details, WindowInfo::InfoToText(@gInfo))
    SetWindowTitle(#WinMain, #AppName + " - " + gInfo\ClassName)
  Else
    ResetStructure(@gInfo, WindowInfo::Info)
    If gCurrent
      SetGadgetText(#Details, "That window no longer exists.")
    Else
      SetGadgetText(#Details, "")
    EndIf
    SetWindowTitle(#WinMain, #AppName)
  EndIf
  DisableGadget(#BtnParent,   Bool(gInfo\Parent = 0))
  DisableGadget(#BtnOwner,    Bool(gInfo\Owner = 0))
  DisableGadget(#BtnTopLevel, Bool(gInfo\TopLevel = 0 Or gInfo\TopLevel = gInfo\hWnd))
  DisableGadget(#BtnFlash,    Bool(gInfo\hWnd = 0))
  DisableGadget(#BtnRefresh,  Bool(gCurrent = 0))
EndProcedure

Procedure Flash(hWnd.i)
  RemoveWindowTimer(#WinMain, #TimerFlash)
  WindowInfo::HighlightWindow(hWnd)
  AddWindowTimer(#WinMain, #TimerFlash, 1200)
EndProcedure

Procedure Inspect(hWnd.i)
  gCurrent = hWnd
  ShowCurrent()
  If gInfo\hWnd
    Flash(gInfo\hWnd)
  EndIf
EndProcedure

; --- Picking -----------------------------------------------------------------

Procedure StartPick()
  If gPicking : ProcedureReturn : EndIf
  gPicking = #True
  gBeforePick = gCurrent
  gHighlighted = 0
  ; GetAsyncKeyState reads physical buttons; follow the user's primary button
  If GetSystemMetrics_(#SM_SWAPBUTTON)
    gPickKey = #VK_RBUTTON
  Else
    gPickKey = #VK_LBUTTON
  EndIf
  RemoveWindowTimer(#WinMain, #TimerFlash)
  SetCapture_(GadgetID(#Finder))
  SetCursor_(LoadCursor_(0, #IDC_CROSS))
  DrawFinder(#True)
  AddWindowTimer(#WinMain, #TimerPick, 30)
EndProcedure

Procedure EndPick(Cancel.i = #False)
  If Not gPicking : ProcedureReturn : EndIf
  gPicking = #False
  gHighlighted = 0
  RemoveWindowTimer(#WinMain, #TimerPick)
  ReleaseCapture_()
  WindowInfo::HighlightHide()
  DrawFinder(#False)
  If Cancel
    gCurrent = gBeforePick
    ShowCurrent()
  EndIf
EndProcedure

Procedure UpdatePick()
  Protected hWnd.i, pid.l

  If GetAsyncKeyState_(#VK_ESCAPE) & $8000
    EndPick(#True)
    ProcedureReturn
  EndIf
  If (GetAsyncKeyState_(gPickKey) & $8000) = 0
    EndPick()
    ProcedureReturn
  EndIf

  SetCursor_(LoadCursor_(0, #IDC_CROSS))
  hWnd = WindowInfo::WindowUnderCursor()

  ; Ignore our own windows
  If hWnd
    GetWindowThreadProcessId_(hWnd, @pid)
    If pid = gOwnPid : hWnd = 0 : EndIf
  EndIf

  If hWnd = 0
    If gHighlighted
      WindowInfo::HighlightHide()
      gHighlighted = 0
    EndIf
  ElseIf hWnd <> gHighlighted
    gHighlighted = hWnd
    If hWnd <> gCurrent
      gCurrent = hWnd
      ShowCurrent()
    EndIf
    WindowInfo::HighlightWindow(hWnd)
  EndIf
EndProcedure

; --- Layout ------------------------------------------------------------------

; Sizes come from each gadget's required size, so the layout holds up with
; any system font, text scaling or DPI setting.
Global gMinWidth.i, gTop.i

Procedure LayoutUI()
  Protected g, x, y, bw, btnH, hintH, chkW, chkH
  Protected w = WindowWidth(#WinMain), h = WindowHeight(#WinMain)

  hintH = GadgetHeight(#Hint, #PB_Gadget_RequiredSize)
  For g = #BtnParent To #BtnCopy
    If GadgetHeight(g, #PB_Gadget_RequiredSize) > btnH
      btnH = GadgetHeight(g, #PB_Gadget_RequiredSize)
    EndIf
  Next
  btnH + 6

  ResizeGadget(#Hint, 64, 10, w - 74, hintH)

  x = 64
  y = 10 + hintH + 6
  For g = #BtnParent To #BtnCopy
    bw = GadgetWidth(g, #PB_Gadget_RequiredSize) + 20
    ResizeGadget(g, x, y, bw, btnH)
    x + bw + 4
  Next

  chkW = GadgetWidth(#ChkOnTop, #PB_Gadget_RequiredSize) + 4
  chkH = GadgetHeight(#ChkOnTop, #PB_Gadget_RequiredSize)
  ResizeGadget(#ChkOnTop, x + 8, y + (btnH - chkH) / 2, chkW, chkH)

  gMinWidth = x + 8 + chkW + 10
  gTop = y + btnH + 10
  If gTop < 64 : gTop = 64 : EndIf     ; never above the bottom of the crosshair box

  ResizeGadget(#Details, 10, gTop, w - 20, h - gTop - 10)
EndProcedure

; --- Icon ------------------------------------------------------------------------
; The .ico is compiled into the program and set on the window directly, so the
; title bar and taskbar icon don't depend on IDE settings.

DataSection
  IconData:
  IncludeBinary "WindowFinder.ico"
EndDataSection

; Returns an HICON from the .ico entry that best fits Wanted pixels.
Procedure.i IconFromIco(*Ico, Wanted.l)
  Protected count, i, w, best = -1, bestW = 0, *entry
  If PeekW(*Ico + 2) <> 1 : ProcedureReturn 0 : EndIf     ; not an icon file
  count = PeekU(*Ico + 4)
  For i = 0 To count - 1
    *entry = *Ico + 6 + i * 16
    w = PeekA(*entry)
    If w = 0 : w = 256 : EndIf
    ; smallest entry that is at least Wanted, otherwise the largest
    If best = -1 Or (w >= Wanted And (bestW < Wanted Or w < bestW)) Or (bestW < Wanted And w > bestW)
      best = i
      bestW = w
    EndIf
  Next
  If best < 0 : ProcedureReturn 0 : EndIf
  *entry = *Ico + 6 + best * 16
  ProcedureReturn CreateIconFromResourceEx_(*Ico + PeekL(*entry + 12), PeekL(*entry + 8), #True, $00030000, Wanted, Wanted, 0)
EndProcedure

Procedure SetWindowIcons(Window)
  Protected hBig   = IconFromIco(?IconData, GetSystemMetrics_(#SM_CXICON))
  Protected hSmall = IconFromIco(?IconData, GetSystemMetrics_(#SM_CXSMICON))
  If hBig   : SendMessage_(WindowID(Window), #WM_SETICON, 1, hBig)   : EndIf   ; ICON_BIG
  If hSmall : SendMessage_(WindowID(Window), #WM_SETICON, 0, hSmall) : EndIf   ; ICON_SMALL
EndProcedure

; =============================================================================

If OpenWindow(#WinMain, 0, 0, 660, 560, #AppName,
              #PB_Window_SystemMenu | #PB_Window_MinimizeGadget | #PB_Window_MaximizeGadget |
              #PB_Window_SizeGadget | #PB_Window_ScreenCentered) = 0
  End
EndIf
SetWindowIcons(#WinMain)
LoadFont(#FontMono, "Consolas", 9)

CanvasGadget(#Finder, 10, 10, 44, 44)
SetGadgetAttribute(#Finder, #PB_Canvas_Cursor, #PB_Cursor_Cross)
GadgetToolTip(#Finder, "Drag onto any window. Esc cancels.")

TextGadget(#Hint, 64, 12, 586, 18, "Drag the crosshair onto any window and release. Esc cancels.")
ButtonGadget(#BtnParent,   64, 32, 70, 24, "Parent")
ButtonGadget(#BtnOwner,   138, 32, 70, 24, "Owner")
ButtonGadget(#BtnTopLevel, 212, 32, 70, 24, "Top-level")
ButtonGadget(#BtnFlash,   286, 32, 70, 24, "Flash")
ButtonGadget(#BtnRefresh, 360, 32, 70, 24, "Refresh")
ButtonGadget(#BtnCopy,    434, 32, 70, 24, "Copy")
CheckBoxGadget(#ChkOnTop, 516, 34, 130, 20, "Always on top")

EditorGadget(#Details, 10, 64, 640, 486, #PB_Editor_ReadOnly)
SetGadgetFont(#Details, FontID(#FontMono))

LayoutUI()
If WindowWidth(#WinMain) < gMinWidth
  ResizeWindow(#WinMain, #PB_Ignore, #PB_Ignore, gMinWidth, #PB_Ignore)
  LayoutUI()
EndIf
WindowBounds(#WinMain, gMinWidth, gTop + 150, #PB_Ignore, #PB_Ignore)

DrawFinder(#False)
ShowCurrent()

Define Event.i
Repeat
  Event = WaitWindowEvent()
  Select Event

    Case #PB_Event_Gadget
      Select EventGadget()
        Case #Finder
          If EventType() = #PB_EventType_LeftButtonDown
            StartPick()
          EndIf
        Case #BtnParent   : Inspect(gInfo\Parent)
        Case #BtnOwner    : Inspect(gInfo\Owner)
        Case #BtnTopLevel : Inspect(gInfo\TopLevel)
        Case #BtnFlash
          If gInfo\hWnd : Flash(gInfo\hWnd) : EndIf
        Case #BtnRefresh  : ShowCurrent()
        Case #BtnCopy     : SetClipboardText(GetGadgetText(#Details))
        Case #ChkOnTop    : StickyWindow(#WinMain, GetGadgetState(#ChkOnTop))
      EndSelect

    Case #PB_Event_Timer
      Select EventTimer()
        Case #TimerPick
          UpdatePick()
        Case #TimerFlash
          RemoveWindowTimer(#WinMain, #TimerFlash)
          If Not gPicking : WindowInfo::HighlightHide() : EndIf
      EndSelect

    Case #PB_Event_SizeWindow
      LayoutUI()

    Case #PB_Event_CloseWindow
      Break

  EndSelect
ForEver

WindowInfo::HighlightHide()
End

; IDE Options = PureBasic 6.x (Windows - x64)
; EnableXP
; DPIAware
; UseIcon = WindowFinder.ico
; Executable = WindowFinder.exe
