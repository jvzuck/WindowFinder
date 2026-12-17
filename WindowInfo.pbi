; =============================================================================
;  WindowInfo.pbi
;  Window picking, highlighting and inspection for Windows (PureBasic 6.x)
;
;  A shared module with no UI of its own. Used by WindowFinder.pb and meant
;  to be included as-is in other projects (e.g. CueAction's window picker).
;
;  All coordinates are PHYSICAL screen pixels: every call that touches
;  coordinates runs with the thread temporarily set to per-monitor-v2 DPI
;  awareness, so results are correct on mixed-DPI multi-monitor setups no
;  matter how the host program is compiled.
; =============================================================================

CompilerIf #PB_Compiler_OS <> #PB_OS_Windows
  CompilerError "WindowInfo.pbi is Windows-only"
CompilerEndIf

DeclareModule WindowInfo

  Structure Info
    hWnd.i
    ClassName.s
    Text.s
    Style.i
    ExStyle.i
    ControlID.i
    Parent.i          ; parent window (child windows only, else 0)
    Owner.i           ; owner window (owned top-level windows)
    TopLevel.i        ; root top-level window (GA_ROOT)
    WindowRect.RECT   ; GetWindowRect, screen coordinates
    FrameRect.RECT    ; visible frame (DWM) for top-level windows, else = WindowRect
    ClientRect.RECT   ; client area, screen coordinates
    ProcessID.l
    ThreadID.l
    ProcessPath.s     ; empty if the process can't be opened (elevated / protected)
    Visible.i
    Enabled.i
    Unicode.i
    Dpi.l             ; 0 if unavailable
    DpiAwareness.s
  EndStructure

  ; --- Finding windows ---
  Declare.i WindowUnderCursor()                 ; deepest visible window under the mouse
  Declare.i WindowAtPoint(x.l, y.l)             ; same, for a physical screen point

  ; --- Inspecting windows ---
  Declare.i GetInfo(hWnd.i, *Info.Info)         ; #True on success
  Declare.s InfoToText(*Info.Info)              ; multi-line report
  Declare.s DescribeWindow(hWnd.i)              ; one line: handle, class, text
  Declare.s GetWindowTextSafe(hWnd.i, MaxChars.l = 4096)
  Declare.s StyleToText(Style.i)
  Declare.s ExStyleToText(ExStyle.i)

  ; --- Highlighting ---
  Declare   HighlightWindow(hWnd.i, Thickness.l = 3, Color.l = $0000FF)
  Declare   HighlightHide()

  ; --- Physical-coordinate scope (nestable) ---
  Declare   BeginPhysical()
  Declare   EndPhysical()

EndDeclareModule


Module WindowInfo

  EnableExplicit

  ; Win32 values, prefixed to avoid clashing with PureBasic's built-in constants
  #WI_GA_PARENT                    = 1
  #WI_GA_ROOT                      = 2
  #WI_GW_OWNER                     = 4
  #WI_GWL_STYLE                    = -16
  #WI_GWL_EXSTYLE                  = -20
  #WI_GWL_ID                       = -12
  #WI_WS_CHILD                     = $40000000
  #WI_WS_POPUP                     = $80000000
  #WI_WM_GETTEXT                   = $000D
  #WI_WM_GETTEXTLENGTH             = $000E
  #WI_WM_ERASEBKGND                = $0014
  #WI_WM_NCHITTEST                 = $0084
  #WI_HTTRANSPARENT                = -1
  #WI_SMTO_ABORTIFHUNG             = $0002
  #WI_PROCESS_QUERY_LIMITED        = $1000
  #WI_DWMWA_EXTENDED_FRAME_BOUNDS  = 9
  #WI_DPI_CONTEXT_PER_MONITOR_V2   = -4
  #WI_HWND_TOPMOST                 = -1
  #WI_SWP_NOACTIVATE               = $0010
  #WI_SWP_SHOWWINDOW               = $0040
  #WI_RGN_DIFF                     = 4
  #WI_LWA_ALPHA                    = 2
  #WI_HIGHLIGHT_EXSTYLE            = $00080000 | $00000020 | $00000080 | $00000008 | $08000000
  ;                                  LAYERED   | TRANSPARENT | TOOLWINDOW | TOPMOST | NOACTIVATE

  ; Functions loaded at run time (not present on older Windows versions)
  Prototype.i Proto_SetThreadDpiCtx(Context.i)
  Prototype.i Proto_GetWindowDpiCtx(hWnd.i)
  Prototype.l Proto_GetAwareness(Context.i)
  Prototype.l Proto_GetDpiForWindow(hWnd.i)
  Prototype.l Proto_DwmGetAttr(hWnd.i, Attribute.l, *Value, Size.l)
  Prototype.i Proto_QueryImageName(hProcess.i, Flags.l, *Buffer, *Size)

  Global InitDone.i
  Global pSetThreadDpiCtx.Proto_SetThreadDpiCtx
  Global pGetWindowDpiCtx.Proto_GetWindowDpiCtx
  Global pGetAwareness.Proto_GetAwareness
  Global pGetDpiForWindow.Proto_GetDpiForWindow
  Global pDwmGetAttr.Proto_DwmGetAttr
  Global pQueryImageName.Proto_QueryImageName

  Global PhysicalDepth.i, PhysicalOldCtx.i

  Global HighlightHwnd.i, HighlightBrush.i
  Global HighlightColor.l = -1, HighlightW.l, HighlightH.l, HighlightB.l
  Global HighlightClass.s = "WindowInfo_Highlight"

  Structure FindState
    x.l
    y.l
    Best.i
    BestArea.q
  EndStructure

  ; ---------------------------------------------------------------------------
  ;  Setup
  ; ---------------------------------------------------------------------------

  Procedure Init()
    Protected lib.i
    If InitDone : ProcedureReturn : EndIf
    InitDone = #True

    lib = OpenLibrary(#PB_Any, "user32.dll")
    If lib
      pSetThreadDpiCtx = GetFunction(lib, "SetThreadDpiAwarenessContext")
      pGetWindowDpiCtx = GetFunction(lib, "GetWindowDpiAwarenessContext")
      pGetAwareness    = GetFunction(lib, "GetAwarenessFromDpiAwarenessContext")
      pGetDpiForWindow = GetFunction(lib, "GetDpiForWindow")
    EndIf

    lib = OpenLibrary(#PB_Any, "dwmapi.dll")
    If lib
      pDwmGetAttr = GetFunction(lib, "DwmGetWindowAttribute")
    EndIf

    lib = OpenLibrary(#PB_Any, "kernel32.dll")
    If lib
      pQueryImageName = GetFunction(lib, "QueryFullProcessImageNameW")
    EndIf
  EndProcedure

  Procedure BeginPhysical()
    Init()
    PhysicalDepth + 1
    If PhysicalDepth = 1 And pSetThreadDpiCtx
      PhysicalOldCtx = pSetThreadDpiCtx(#WI_DPI_CONTEXT_PER_MONITOR_V2)
    EndIf
  EndProcedure

  Procedure EndPhysical()
    If PhysicalDepth > 0
      PhysicalDepth - 1
      If PhysicalDepth = 0 And pSetThreadDpiCtx And PhysicalOldCtx
        pSetThreadDpiCtx(PhysicalOldCtx)
        PhysicalOldCtx = 0
      EndIf
    EndIf
  EndProcedure

  ; ---------------------------------------------------------------------------
  ;  Finding windows
  ; ---------------------------------------------------------------------------

  ; Picks the smallest visible descendant that contains the point. Unlike
  ; WindowFromPoint alone, this finds disabled controls and looks through
  ; group boxes.
  Procedure.i EnumFindProc(hWnd.i, *State.FindState)
    Protected r.RECT, area.q
    If IsWindowVisible_(hWnd) And GetWindowRect_(hWnd, @r)
      If *State\x >= r\left And *State\x < r\right And *State\y >= r\top And *State\y < r\bottom
        area = (r\right - r\left) * (r\bottom - r\top)
        If area < *State\BestArea
          *State\BestArea = area
          *State\Best = hWnd
        EndIf
      EndIf
    EndIf
    ProcedureReturn #True
  EndProcedure

  Procedure.i WindowAtPoint(x.l, y.l)
    Protected pt.POINT, hWnd.i, root.i, r.RECT, state.FindState
    BeginPhysical()
    pt\x = x
    pt\y = y
    CompilerIf #PB_Compiler_Processor = #PB_Processor_x64
      hWnd = WindowFromPoint_(PeekQ(@pt))
    CompilerElse
      hWnd = WindowFromPoint_(pt\x, pt\y)
    CompilerEndIf

    If hWnd
      root = GetAncestor_(hWnd, #WI_GA_ROOT)
      If root = 0 : root = hWnd : EndIf
      state\x = x
      state\y = y
      state\Best = hWnd
      If GetWindowRect_(hWnd, @r)
        state\BestArea = (r\right - r\left) * (r\bottom - r\top)
      Else
        state\BestArea = $7FFFFFFFFFFFFFFF
      EndIf
      EnumChildWindows_(root, @EnumFindProc(), @state)
      hWnd = state\Best
    EndIf
    EndPhysical()
    ProcedureReturn hWnd
  EndProcedure

  Procedure.i WindowUnderCursor()
    Protected pt.POINT, hWnd.i
    BeginPhysical()
    If GetCursorPos_(@pt)
      hWnd = WindowAtPoint(pt\x, pt\y)
    EndIf
    EndPhysical()
    ProcedureReturn hWnd
  EndProcedure

  ; ---------------------------------------------------------------------------
  ;  Inspecting windows
  ; ---------------------------------------------------------------------------

  ; WM_GETTEXT works across processes (GetWindowText doesn't for controls).
  ; The timeout keeps a hung target from freezing us.
  Procedure.s GetWindowTextSafe(hWnd.i, MaxChars.l = 4096)
    Protected length.i, copied.i, *buffer, text.s
    If SendMessageTimeout_(hWnd, #WI_WM_GETTEXTLENGTH, 0, 0, #WI_SMTO_ABORTIFHUNG, 250, @length) = 0
      ProcedureReturn ""
    EndIf
    If length <= 0 : ProcedureReturn "" : EndIf
    If length > MaxChars : length = MaxChars : EndIf
    *buffer = AllocateMemory((length + 1) * SizeOf(Character))
    If *buffer
      If SendMessageTimeout_(hWnd, #WI_WM_GETTEXT, length + 1, *buffer, #WI_SMTO_ABORTIFHUNG, 250, @copied)
        text = PeekS(*buffer)
      EndIf
      FreeMemory(*buffer)
    EndIf
    ProcedureReturn text
  EndProcedure

  Procedure.s GetProcessPath(ProcessID.l)
    Protected hProcess.i, size.l, buffer.s, result.s
    Init()
    If pQueryImageName = 0 : ProcedureReturn "" : EndIf
    hProcess = OpenProcess_(#WI_PROCESS_QUERY_LIMITED, #False, ProcessID)
    If hProcess
      size = 1024
      buffer = Space(size)
      If pQueryImageName(hProcess, 0, @buffer, @size)
        result = Left(buffer, size)
      EndIf
      CloseHandle_(hProcess)
    EndIf
    ProcedureReturn result
  EndProcedure

  Procedure.i GetInfo(hWnd.i, *Info.Info)
    Protected className.s, pid.l, rc.RECT, pt.POINT, ctx.i
    Init()
    ResetStructure(*Info, Info)
    If hWnd = 0 Or IsWindow_(hWnd) = 0
      ProcedureReturn #False
    EndIf

    BeginPhysical()

    *Info\hWnd = hWnd
    className = Space(256)
    GetClassName_(hWnd, @className, 256)
    *Info\ClassName = PeekS(@className)
    *Info\Text      = GetWindowTextSafe(hWnd)
    *Info\Style     = GetWindowLongPtr_(hWnd, #WI_GWL_STYLE) & $FFFFFFFF
    *Info\ExStyle   = GetWindowLongPtr_(hWnd, #WI_GWL_EXSTYLE) & $FFFFFFFF

    If *Info\Style & #WI_WS_CHILD
      *Info\ControlID = GetWindowLongPtr_(hWnd, #WI_GWL_ID)
      *Info\Parent    = GetAncestor_(hWnd, #WI_GA_PARENT)
    EndIf
    *Info\Owner    = GetWindow_(hWnd, #WI_GW_OWNER)
    *Info\TopLevel = GetAncestor_(hWnd, #WI_GA_ROOT)

    GetWindowRect_(hWnd, @*Info\WindowRect)
    CopyMemory(@*Info\WindowRect, @*Info\FrameRect, SizeOf(RECT))
    If (*Info\Style & #WI_WS_CHILD) = 0 And pDwmGetAttr
      If pDwmGetAttr(hWnd, #WI_DWMWA_EXTENDED_FRAME_BOUNDS, @rc, SizeOf(RECT)) = 0
        CopyMemory(@rc, @*Info\FrameRect, SizeOf(RECT))
      EndIf
    EndIf

    If GetClientRect_(hWnd, @rc)
      pt\x = 0 : pt\y = 0
      ClientToScreen_(hWnd, @pt)
      *Info\ClientRect\left   = pt\x + rc\left
      *Info\ClientRect\top    = pt\y + rc\top
      *Info\ClientRect\right  = pt\x + rc\right
      *Info\ClientRect\bottom = pt\y + rc\bottom
    EndIf

    *Info\ThreadID    = GetWindowThreadProcessId_(hWnd, @pid)
    *Info\ProcessID   = pid
    *Info\ProcessPath = GetProcessPath(pid)

    *Info\Visible = Bool(IsWindowVisible_(hWnd))
    *Info\Enabled = Bool(IsWindowEnabled_(hWnd))
    *Info\Unicode = Bool(IsWindowUnicode_(hWnd))

    If pGetDpiForWindow
      *Info\Dpi = pGetDpiForWindow(hWnd)
    EndIf
    If pGetWindowDpiCtx And pGetAwareness
      ctx = pGetWindowDpiCtx(hWnd)
      Select pGetAwareness(ctx)
        Case 0 : *Info\DpiAwareness = "DPI unaware (bitmap-scaled)"
        Case 1 : *Info\DpiAwareness = "System DPI aware"
        Case 2 : *Info\DpiAwareness = "Per-monitor DPI aware"
        Default : *Info\DpiAwareness = "Unknown DPI awareness"
      EndSelect
    EndIf

    EndPhysical()
    ProcedureReturn #True
  EndProcedure

  ; ---------------------------------------------------------------------------
  ;  Formatting
  ; ---------------------------------------------------------------------------

  Procedure.s HexL(Value.i)
    ProcedureReturn "$" + RSet(Hex(Value, #PB_Long), 8, "0")
  EndProcedure

  Procedure.s HandleHex(hWnd.i)
    ProcedureReturn "$" + RSet(Hex(hWnd), 8, "0")
  EndProcedure

  Procedure.s QuoteText(Text.s, MaxChars.l)
    Text = ReplaceString(Text, #CR$, "\r")
    Text = ReplaceString(Text, #LF$, "\n")
    Text = ReplaceString(Text, #TAB$, "\t")
    If Len(Text) > MaxChars
      Text = Left(Text, MaxChars) + "..."
    EndIf
    ProcedureReturn Chr(34) + Text + Chr(34)
  EndProcedure

  Procedure.s RectText(*r.RECT)
    ProcedureReturn "(" + Str(*r\left) + ", " + Str(*r\top) + ") - (" + Str(*r\right) + ", " + Str(*r\bottom) + ")   " +
                    Str(*r\right - *r\left) + " x " + Str(*r\bottom - *r\top)
  EndProcedure

  Procedure.s InfoLine(Label.s, Value.s)
    ProcedureReturn LSet(Label, 15) + Value + #CRLF$
  EndProcedure

  ; Returns "NAME | " if all bits of Flag are set in *Rest, and clears them.
  Procedure.s FlagName(*Rest.Integer, Flag.i, Name.s)
    If Flag And (*Rest\i & Flag) = Flag
      *Rest\i = *Rest\i & ~Flag
      ProcedureReturn Name + " | "
    EndIf
    ProcedureReturn ""
  EndProcedure

  Procedure.s FinishFlags(Text.s, Rest.i, RestLabel.s)
    If Rest
      Text + RestLabel + "$" + Hex(Rest, #PB_Long)
    ElseIf Right(Text, 3) = " | "
      Text = Left(Text, Len(Text) - 3)
    EndIf
    ProcedureReturn Text
  EndProcedure

  Procedure.s StyleToText(Style.i)
    Protected s.s, rest.i = Style & $FFFFFFFF
    Protected isChild.i = Bool(rest & #WI_WS_CHILD)
    s + FlagName(@rest, $80000000, "WS_POPUP")
    s + FlagName(@rest, $40000000, "WS_CHILD")
    s + FlagName(@rest, $20000000, "WS_MINIMIZE")
    s + FlagName(@rest, $10000000, "WS_VISIBLE")
    s + FlagName(@rest, $08000000, "WS_DISABLED")
    s + FlagName(@rest, $04000000, "WS_CLIPSIBLINGS")
    s + FlagName(@rest, $02000000, "WS_CLIPCHILDREN")
    s + FlagName(@rest, $01000000, "WS_MAXIMIZE")
    s + FlagName(@rest, $00C00000, "WS_CAPTION")
    s + FlagName(@rest, $00800000, "WS_BORDER")
    s + FlagName(@rest, $00400000, "WS_DLGFRAME")
    s + FlagName(@rest, $00200000, "WS_VSCROLL")
    s + FlagName(@rest, $00100000, "WS_HSCROLL")
    s + FlagName(@rest, $00080000, "WS_SYSMENU")
    s + FlagName(@rest, $00040000, "WS_THICKFRAME")
    If isChild
      s + FlagName(@rest, $00020000, "WS_GROUP")
      s + FlagName(@rest, $00010000, "WS_TABSTOP")
    Else
      s + FlagName(@rest, $00020000, "WS_MINIMIZEBOX")
      s + FlagName(@rest, $00010000, "WS_MAXIMIZEBOX")
    EndIf
    ProcedureReturn FinishFlags(s, rest, "class-specific ")
  EndProcedure

  Procedure.s ExStyleToText(ExStyle.i)
    Protected s.s, rest.i = ExStyle & $FFFFFFFF
    s + FlagName(@rest, $00000001, "WS_EX_DLGMODALFRAME")
    s + FlagName(@rest, $00000004, "WS_EX_NOPARENTNOTIFY")
    s + FlagName(@rest, $00000008, "WS_EX_TOPMOST")
    s + FlagName(@rest, $00000010, "WS_EX_ACCEPTFILES")
    s + FlagName(@rest, $00000020, "WS_EX_TRANSPARENT")
    s + FlagName(@rest, $00000040, "WS_EX_MDICHILD")
    s + FlagName(@rest, $00000080, "WS_EX_TOOLWINDOW")
    s + FlagName(@rest, $00000100, "WS_EX_WINDOWEDGE")
    s + FlagName(@rest, $00000200, "WS_EX_CLIENTEDGE")
    s + FlagName(@rest, $00000400, "WS_EX_CONTEXTHELP")
    s + FlagName(@rest, $00001000, "WS_EX_RIGHT")
    s + FlagName(@rest, $00002000, "WS_EX_RTLREADING")
    s + FlagName(@rest, $00004000, "WS_EX_LEFTSCROLLBAR")
    s + FlagName(@rest, $00010000, "WS_EX_CONTROLPARENT")
    s + FlagName(@rest, $00020000, "WS_EX_STATICEDGE")
    s + FlagName(@rest, $00040000, "WS_EX_APPWINDOW")
    s + FlagName(@rest, $00080000, "WS_EX_LAYERED")
    s + FlagName(@rest, $00100000, "WS_EX_NOINHERITLAYOUT")
    s + FlagName(@rest, $00200000, "WS_EX_NOREDIRECTIONBITMAP")
    s + FlagName(@rest, $00400000, "WS_EX_LAYOUTRTL")
    s + FlagName(@rest, $02000000, "WS_EX_COMPOSITED")
    s + FlagName(@rest, $08000000, "WS_EX_NOACTIVATE")
    s = FinishFlags(s, rest, "other ")
    If s = "" : s = "(none)" : EndIf
    ProcedureReturn s
  EndProcedure

  Procedure.s DescribeWindow(hWnd.i)
    Protected className.s
    If hWnd = 0 Or IsWindow_(hWnd) = 0
      ProcedureReturn "(none)"
    EndIf
    className = Space(256)
    GetClassName_(hWnd, @className, 256)
    ProcedureReturn HandleHex(hWnd) + "  " + PeekS(@className) + "  " + QuoteText(GetWindowTextSafe(hWnd, 200), 60)
  EndProcedure

  Procedure.s InfoToText(*Info.Info)
    Protected s.s, state.s, path.s
    If *Info\hWnd = 0 : ProcedureReturn "" : EndIf

    s + InfoLine("Handle", HandleHex(*Info\hWnd))
    s + InfoLine("Class", *Info\ClassName)
    s + InfoLine("Text", QuoteText(*Info\Text, 300))
    s + InfoLine("Style", HexL(*Info\Style) + "  " + StyleToText(*Info\Style))
    s + InfoLine("ExStyle", HexL(*Info\ExStyle) + "  " + ExStyleToText(*Info\ExStyle))
    If *Info\Style & #WI_WS_CHILD
      s + InfoLine("Control ID", Str(*Info\ControlID) + "  ($" + Hex(*Info\ControlID) + ")")
    EndIf
    s + #CRLF$
    s + InfoLine("Window rect", RectText(@*Info\WindowRect))
    If (*Info\Style & #WI_WS_CHILD) = 0
      s + InfoLine("Visible frame", RectText(@*Info\FrameRect))
    EndIf
    s + InfoLine("Client rect", RectText(@*Info\ClientRect))
    s + #CRLF$
    s + InfoLine("Parent", DescribeWindow(*Info\Parent))
    s + InfoLine("Owner", DescribeWindow(*Info\Owner))
    If *Info\TopLevel And *Info\TopLevel <> *Info\hWnd
      s + InfoLine("Top-level", DescribeWindow(*Info\TopLevel))
    EndIf
    s + #CRLF$
    path = *Info\ProcessPath
    If path = ""
      path = "(path unavailable - process may be elevated or protected)"
    Else
      path = GetFilePart(path) + "   " + path
    EndIf
    s + InfoLine("Process", Str(*Info\ProcessID) + "  " + path)
    s + InfoLine("Thread", Str(*Info\ThreadID))

    If *Info\Visible : state = "Visible" : Else : state = "Hidden" : EndIf
    If *Info\Enabled : state + ", Enabled" : Else : state + ", Disabled" : EndIf
    If *Info\Unicode : state + ", Unicode" : Else : state + ", ANSI" : EndIf
    s + InfoLine("State", state)

    If *Info\Dpi
      s + InfoLine("DPI", Str(*Info\Dpi) + " (" + Str(*Info\Dpi * 100 / 96) + "%)  " + *Info\DpiAwareness)
    EndIf

    s + #CRLF$ + "Coordinates are physical screen pixels."
    ProcedureReturn s
  EndProcedure

  ; ---------------------------------------------------------------------------
  ;  Highlight overlay
  ;  A click-through, topmost, layered popup shaped into a frame by a window
  ;  region. Nothing is drawn on the target window, so no flicker or leftovers.
  ; ---------------------------------------------------------------------------

  Procedure.i HighlightProc(hWnd.i, Msg.i, wParam.i, lParam.i)
    Protected rc.RECT
    Select Msg
      Case #WI_WM_NCHITTEST
        ProcedureReturn #WI_HTTRANSPARENT
      Case #WI_WM_ERASEBKGND
        GetClientRect_(hWnd, @rc)
        FillRect_(wParam, @rc, HighlightBrush)
        ProcedureReturn 1
    EndSelect
    ProcedureReturn DefWindowProc_(hWnd, Msg, wParam, lParam)
  EndProcedure

  Procedure.i EnsureHighlight()
    Protected wc.WNDCLASSEX
    If HighlightHwnd And IsWindow_(HighlightHwnd)
      ProcedureReturn HighlightHwnd
    EndIf
    wc\cbSize        = SizeOf(WNDCLASSEX)
    wc\lpfnWndProc   = @HighlightProc()
    wc\hInstance     = GetModuleHandle_(0)
    wc\hCursor       = LoadCursor_(0, #IDC_ARROW)
    wc\lpszClassName = @HighlightClass
    RegisterClassEx_(@wc)   ; fails harmlessly if already registered

    ; Created inside the physical scope so the overlay itself is
    ; per-monitor aware and is never scaled by Windows.
    BeginPhysical()
    HighlightHwnd = CreateWindowEx_(#WI_HIGHLIGHT_EXSTYLE, HighlightClass, "", #WI_WS_POPUP,
                                    0, 0, 0, 0, 0, 0, wc\hInstance, 0)
    EndPhysical()

    If HighlightHwnd
      SetLayeredWindowAttributes_(HighlightHwnd, 0, 255, #WI_LWA_ALPHA)
      HighlightW = 0 : HighlightH = 0
    EndIf
    ProcedureReturn HighlightHwnd
  EndProcedure

  Procedure HighlightHide()
    If HighlightHwnd And IsWindow_(HighlightHwnd)
      ShowWindow_(HighlightHwnd, #SW_HIDE)
    EndIf
  EndProcedure

  Procedure HighlightWindow(hWnd.i, Thickness.l = 3, Color.l = $0000FF)
    Protected r.RECT, w.l, h.l, rgnOuter.i, rgnInner.i, gotFrame.i
    Init()
    If hWnd = 0 Or IsWindow_(hWnd) = 0
      HighlightHide()
      ProcedureReturn
    EndIf
    If EnsureHighlight() = 0 : ProcedureReturn : EndIf
    If Thickness < 1 : Thickness = 1 : EndIf

    BeginPhysical()

    ; Top-level windows: use the visible frame, not the invisible resize border
    If (GetWindowLongPtr_(hWnd, #WI_GWL_STYLE) & #WI_WS_CHILD) = 0 And pDwmGetAttr
      If pDwmGetAttr(hWnd, #WI_DWMWA_EXTENDED_FRAME_BOUNDS, @r, SizeOf(RECT)) = 0
        gotFrame = #True
      EndIf
    EndIf
    If Not gotFrame
      GetWindowRect_(hWnd, @r)
    EndIf

    w = r\right - r\left
    h = r\bottom - r\top
    If w > 0 And h > 0
      If Color <> HighlightColor
        If HighlightBrush : DeleteObject_(HighlightBrush) : EndIf
        HighlightBrush = CreateSolidBrush_(Color)
        HighlightColor = Color
        InvalidateRect_(HighlightHwnd, 0, #True)
      EndIf

      If w <> HighlightW Or h <> HighlightH Or Thickness <> HighlightB
        rgnOuter = CreateRectRgn_(0, 0, w, h)
        If w > Thickness * 2 And h > Thickness * 2
          rgnInner = CreateRectRgn_(Thickness, Thickness, w - Thickness, h - Thickness)
          CombineRgn_(rgnOuter, rgnOuter, rgnInner, #WI_RGN_DIFF)
          DeleteObject_(rgnInner)
        EndIf
        SetWindowRgn_(HighlightHwnd, rgnOuter, #True)   ; the system now owns rgnOuter
        HighlightW = w : HighlightH = h : HighlightB = Thickness
      EndIf

      SetWindowPos_(HighlightHwnd, #WI_HWND_TOPMOST, r\left, r\top, w, h,
                    #WI_SWP_NOACTIVATE | #WI_SWP_SHOWWINDOW)
    Else
      HighlightHide()
    EndIf

    EndPhysical()
  EndProcedure

EndModule
