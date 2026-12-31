#Persistent
#NoTrayIcon
#SingleInstance,off
SetTitleMatchMode,RegEx
SetWorkingDir,%A_ScriptDir%
SetBatchLines,-1
If FileExist(A_ScriptDir "\resources\Main.ico")
	Menu,tray,icon,%A_ScriptDir%\resources\Main.ico

; ボタン情報を管理するグローバル配列
global CustomButtons := {}
global CustomTooltips := {} ;独自ツールチップ管理用配列
global ActiveBtnHwnd := 0
global HoverBtnHwnd := 0
global ActiveClearHwnd := 0 ;押下中のComboBoxクリアボタンHWND
global GdipToken := 0
global Opt_ParseURL   := 1
global Opt_Deduplicate := 1
global Opt_Append     := 0
global SiteRulesList := [] ; ルールオブジェクトの配列 [{Enabled:1, Pattern:"...", Template:"...", Note:"..."}]
global Aria2ExcludeList := [] ; aria2c除外リスト [{Enabled:1, Pattern:"...", Note:"..."}]
global SortOrderList := [] ; Sort Priority (-S) の並び順リスト
global UserSortPresets := [] ; ユーザー作成プリセット [{Name:"...", Order:"...", Values:"..."}]
global FormatPresetsList := [] ;Format (-f) プリセット [{Name:"...", Value:"..."}]
global ExtraPresetsList  := [] ;Extra Options プリセット [{Name:"...", Value:"..."}]
global Opt_FormatPresetAppend := 0 ;Formatプリセット追記モード
global Opt_ExtraPresetAppend  := 0 ;Extra Optionsプリセット追記モード
global PendingTipHwnd := 0, ActiveTipHwnd := 0, SuppressTipHwnd := 0, LastTipHideTick := 0
global DataDir := GetWritableDataDir()
global DefaultDlDir := GetWindowsDownloadsDir() "\GAWA Downloader"
global IniFile := DataDir "\settings.ini"
global HistoryFile := DataDir "\history.tsv"
global MaxHistoryItems := 500
if !FileExist(IniFile)
	FileAppend, `r`n, %IniFile%, UTF-16
global ViewMode := "Standard" ;"Standard"（標準） または "Mini"（ミニ表示）
global PasteFeedbackText := "" ;貼り付け結果の一時フィードバック文字列
global PasteFeedbackIsError := false
global PasteFeedbackFlashHidden := false
global PasteFeedbackBlinkCount := 0
global LastMoveHwnd := 0

; 保存・復元したいコントロールの変数名一覧
global SaveControls := [ "V_res", "V_fps", "V_hdr", "V_size"
                       , "V_vcodec", "V_vbr", "V_vext", "V_proto"
                       , "V_acodec", "V_abr", "V_aext", "V_alang"
                       , "V_format", "V_extra_options"
                       , "V_filename_template", "V_title_limit", "V_prefix", "V_suffix", "V_clear_affix"
                       , "V_dl_dir", "V_tmp_dir", "V_same_dl_path"
                       , "V_referer", "V_same_video_url", "V_cookies", "V_fragments"
                       , "V_auto_retry", "V_no_playlist", "V_first_video_only"
                       , "V_keep_timestamp", "V_embed_chapters", "V_embed_thumbnail", "V_extract_audio_only"
                       , "V_aria2c", "V_aria2c_split"
                       , "V_window_behavior", "V_sequential"
                       , "V_tool_version", "V_custom_cmd"
                       , "Opt_ParseURL", "Opt_Deduplicate", "Opt_Append", "Path_ytdlp", "Path_ffmpeg", "Path_aria2c", "Path_deno", "Disable_deno", "ViewMode", "MaxHistoryItems" ]

; プルダウンの「履歴リスト自体」も保存したいComboBox一覧
global HistoryCombos := [ "V_dl_dir", "V_tmp_dir", "V_prefix", "V_suffix", "V_custom_cmd", "V_format", "V_extra_options", "V_fragments", "V_aria2c_split", "V_referer", "V_title_limit" ]

global Path_ytdlp  := ""
global Path_ffmpeg := ""
global Path_aria2c := ""
global Path_deno   := ""
global Disable_deno := 0  ; 

; 無効化されたEdit/ComboBoxの背景色を暗いグレーにする設定
DisabledBgColor := 0xD0C6C1 ; BGR形式（元の薄いグレーに戻す場合は 0xD5D8D7）
hBrushDisabled := DllCall("CreateSolidBrush", "UInt", DisabledBgColor, "Ptr")
;ReadOnly Edit（Preview Command / Version Information）用のダーク背景ブラシ（RGB: 272C3A -> BGR: 0x3A2C27）
hBrushReadOnly := DllCall("CreateSolidBrush", "UInt", 0x3A2C27, "Ptr")
OnMessage(0x0138, "WM_CTLCOLORSTATIC")
WM_CTLCOLORSTATIC(wParam, lParam){
	global DisabledBgColor, hBrushDisabled, hBrushReadOnly, H_sub_gui
	If !DllCall("IsWindowEnabled", "Ptr", lParam){
		DllCall("SetTextColor", "Ptr", wParam, "UInt", 0x888888)
		DllCall("SetBkColor", "Ptr", wParam, "UInt", DisabledBgColor)
		return hBrushDisabled
	}
	;Preview Command / Version Information の ReadOnly Edit ボックスをメイン画面と同色にする
	If (lParam = H_sub_gui) {
		DllCall("SetTextColor", "Ptr", wParam, "UInt", 0xF4EEE9) ; RGB: E9EEF4 -> BGR: 0xF4EEE9
		DllCall("SetBkColor", "Ptr", wParam, "UInt", 0x3A2C27)   ; RGB: 272C3A -> BGR: 0x3A2C27
		return hBrushReadOnly
	}
}

x:="""" ;ダブルクォーテーション1つを変数 x に格納
console_title:="--console-title --progress-template ""download-title:Downloading... | %(progress._percent_str)s | %(progress._speed_str)s | ETA: %(progress._eta_str)s | %(info.title)s.%(info.ext)s - GAWA Downloader"""

; ==============================================================================
; 画面作業領域とDPI倍率に合わせた自動フィット関数（ミニ表示用）
; ==============================================================================
global UiScale := 1.0

CalcAutoFitScale(baseW, baseH) {
    global IniFile
    dpiScale := A_ScreenDPI / 96.0
    SysGet, Mon, MonitorWorkArea
    workW := MonRight - MonLeft
    workH := MonBottom - MonTop

    ; 前回保存された Main_Mini の位置がある場合は、そのモニターの作業領域を優先取得
    IniRead, posStr, %IniFile%, WindowPos, Main_Mini, ERROR
    parts := StrSplit(posStr, "|")
    if (parts[1] = "PHYS" && parts.Length() >= 5) {
        VarSetCapacity(rc, 16, 0)
        NumPut(parts[2], rc, 0, "Int"), NumPut(parts[3], rc, 4, "Int")
        NumPut(parts[2] + parts[4], rc, 8, "Int"), NumPut(parts[3] + parts[5], rc, 12, "Int")
        hMon := DllCall("MonitorFromRect", "Ptr", &rc, "UInt", 0, "Ptr")
        if (hMon) {
            VarSetCapacity(mi, 40, 0), NumPut(40, mi, 0, "UInt")
            if (DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", &mi)) {
                workW := NumGet(mi, 28, "Int") - NumGet(mi, 20, "Int")
                workH := NumGet(mi, 32, "Int") - NumGet(mi, 24, "Int")
            }
        }
    }

    estW := (baseW + 20) * dpiScale
    estH := (baseH + 45) * dpiScale

    scaleW := (workW * 0.94) / estW
    scaleH := (workH * 0.94) / estH
    scale := (scaleW < scaleH) ? scaleW : scaleH

    return (scale < 1.0) ? scale : 1.0
}


S_Opt(optStr) {
    global UiScale
    if (UiScale >= 1.0)
        return optStr
    pos := 1
    while (pos := RegExMatch(optStr, "i)\b([xywh])(-?\d+)", m, pos)) {
        val := Round(m2 * UiScale)
        if ((m1 = "w" || m1 = "h") && m2 > 0 && val < 1)
            val := 1
        rep := m1 . val
        optStr := SubStr(optStr, 1, pos - 1) . rep . SubStr(optStr, pos + StrLen(m))
        pos += StrLen(rep)
    }
    return optStr
}

S_Font(fontOpt) {
    global UiScale
    if (UiScale >= 1.0)
        return fontOpt
    if RegExMatch(fontOpt, "i)\bs(\d+(?:\.\d+)?)", m) {
        newS := Max(6.5, Round(m1 * UiScale, 1))
        fontOpt := RegExReplace(fontOpt, "i)\bs\d+(?:\.\d+)?", "s" newS, , 1)
    }
    return fontOpt
}

S_Val(v) {
    global UiScale
    return (UiScale >= 1.0) ? v : Round(v * UiScale)
}

; マウス・キーボードイベントの監視（初回1回のみ登録）
OnMessage(0x0200, "WM_MOUSEMOVE")
OnMessage(0x02A3, "WM_MOUSELEAVE")
OnMessage(0x0201, "WM_LBUTTONDOWN")
OnMessage(0x0203, "WM_LBUTTONDBLCLK")
OnMessage(0x0202, "WM_LBUTTONUP")
OnMessage(0x0100, "WM_KEYDOWN")
OnMessage(0x0006, "WM_ACTIVATE") ;ウィンドウ非アクティブ化を検知

; 起動時にViewModeとリスト設定を初回1回だけ読み込む
IniRead, initMode, %IniFile%, Controls, ViewMode, Standard
ViewMode := (initMode = "Mini") ? "Mini" : "Standard"
Gosub, LoadAria2ExcludeFromIni
Gosub, LoadSiteRulesFromIni
Gosub, LoadSortOrderFromIni
Gosub, LoadUserSortPresetsFromIni
Gosub, LoadTextPresetsFromIni ; 
Gosub, BuildMainGui
return

; ==============================================================================
; メインGUI構築・再構築サブルーチン（標準表示 / ミニ表示 共通）
; ==============================================================================
BuildMainGui:
SetTimer, OnShowDelayedTooltip, Off
PendingTipHwnd := 0
ActiveTipHwnd := 0
SuppressTipHwnd := 0
hUrlCount := 0

; 再構築時のリソースクリーンアップ
if (IsObject(ComboClearMap)) {
    For key, info in ComboClearMap {
        if (IsObject(info) && info.ctrlVar = key) {
            DllCall("DeleteObject", "Ptr", info.hBmpNormal)
            DllCall("DeleteObject", "Ptr", info.hBmpHover)
            DllCall("DeleteObject", "Ptr", info.hBmpPress)
        }
    }
}
ComboClearMap := {}
NumericComboEditMap := {}
NumericComboHwndMap := {}
ActiveBtnHwnd := 0
HoverBtnHwnd := 0
ActiveClearHwnd := 0
LastMoveHwnd := 0

; 既存ツールチップの破棄
For tipHwnd, tipObj in CustomTooltips {
    if (IsObject(tipObj))
        Gui, % tipObj.GuiName ":Destroy"
}
CustomTooltips := {}

; メインGUIのボタン情報のみクリア（サブGUI用は残す）
newButtons := {}
For k, b in CustomButtons {
    if (IsObject(b) && b.GuiName != "1") {
        newButtons[k] := b
    } else if (IsObject(b) && b.IsIcon && b.Name = k) {
        DllCall("DeleteObject", "Ptr", b.BmpNormal)
        DllCall("DeleteObject", "Ptr", b.BmpHover)
        DllCall("DeleteObject", "Ptr", b.BmpPress)
        DllCall("DeleteObject", "Ptr", b.BmpDis)
    }
}
CustomButtons := newButtons

Gui, 1:Destroy
Gui, 1:Default
Gui, 1:+Delimiter`n
Gui, 1:Color, 414756, 272C3A

If (ViewMode = "Mini") {
    ; ==========================================================================
    ; 【ミニ表示モード】w1160 × h692（高DPI環境でも自動フィット）
    ; ==========================================================================
    UiScale := CalcAutoFitScale(1160, 692)

    Gui,Font,% S_Font("s10 cE9EEF4 w600"),Segoe UI
; 変更前: Gui,Add,Edit,% S_Opt("x12 y46 w1136 h111") " -Wrap HScroll vV_Edit gCheckURLs", %Saved_V_Edit%
Gui,Add,Edit,% S_Opt("x12 y46 w1136 h111") " -Wrap HScroll vV_Edit gCheckURLs"

    Gui,Font,% S_Font("s10 w500"),
    Gui,Add,DropDownList,% S_Opt("x76 y201 w76") " vV_res",`n`nMax`n8K`n4K`n1440p`n1080p`n~1080p`n720p`n~720p`n540p`n480p`n360p`n240p`n144p`nMin
    Gui,Add,DropDownList,% S_Opt("x156 y201 w76") " vV_fps",`n`nMax`n120fps`n60fps`n~60fps`n50fps`n30fps`n~30fps`n25fps`n24fps`nMin
    Gui,Add,DropDownList,% S_Opt("x236 y201 w76") " vV_hdr",`n`nMax`nDV`nHDR12`nHDR10+`nHDR10`nHLG`nSDR`nNo HDR`nMin
    Gui,Add,DropDownList,% S_Opt("x316 y201 w76") " vV_size",`n`nMax`n~10G`n~5G`n~2G`n~1G`n~500M`n~300M`n~100M`n~50M`n~25M`n~10M`nMin
    Gui,Add,DropDownList,% S_Opt("x76 y244 w76") " vV_vcodec",`n`nAV1`nVP9.2`nVP9`nHEVC`nH.264`nVP8`nProRes`nTheora`nMPEG-4`nNo AV1
    Gui,Add,DropDownList,% S_Opt("x156 y244 w76") " vV_vbr",`n`nMax`n~50M`n~30M`n~20M`n~10M`n~5M`n~3M`n~2M`n~1.5M`n~1M`n~500k`nMin
    Gui,Add,DropDownList,% S_Opt("x236 y244 w76") " vV_vext",`n`nMP4`nWebM`nMKV`nMOV`nFLV`nAVI`n3GP
    Gui,Add,DropDownList,% S_Opt("x316 y244 w76") " vV_proto",`n`nHTTPS`nDASH`nM3U8`nHTTP`nFTP`nRTMP`nRTSP`nNo M3U8
    Gui,Add,DropDownList,% S_Opt("x76 y287 w76") " vV_acodec",`n`nFLAC`nALAC`nWAV`nOpus`nAAC`nVorbis`nAC3`nEAC3`nDTS`nMP3
    Gui,Add,DropDownList,% S_Opt("x156 y287 w76") " vV_abr",`n`nMax`n~320k`n~256k`n~192k`n~160k`n~128k`n~96k`n~64k`n~48k`n~32k`nMin
    Gui,Add,DropDownList,% S_Opt("x236 y287 w76") " vV_aext",`n`nM4A`nWebM`nOpus`nFLAC`nWAV`nOGG`nMP3`nAAC
    Gui,Add,DropDownList,% S_Opt("x316 y287 w76") " vV_alang",`n`nOrig`nAr`nCs`nDa`nDe`nEl`nEn`nEs`nFi`nFr`nHe`nHi`nHu`nId`nIt`nJa`nKo`nMs`nNl`nNo`nPl`nPt`nPt-BR`nRo`nRu`nSv`nTh`nTl`nTr`nUk`nVi`nZh`nZh-Hans`nZh-Hant`nNo Orig
    Gui,Add,ComboBox,% S_Opt("x427 y201 w372") " vV_format gOnClearableComboChange hwndhComboFormat",
    Gui,Add,ComboBox,% S_Opt("x427 y279 w372") " vV_extra_options gOnClearableComboChange hwndhExtraOptions",

    Gui,Font,% S_Font("s10.5 w600"),
    AddCustomGroupBox(S_Val(63), S_Val(177), S_Val(341), S_Val(144), S_Val(16), S_Val(11), "Sort Priority (-S)", "E8F3FD", "80889F", "414756")
    AddCustomGroupBox(S_Val(414), S_Val(177), S_Val(397), S_Val(66), S_Val(16), S_Val(11), "Format (-f)", "E8F3FD", "80889F", "414756")
    AddCustomGroupBox(S_Val(414), S_Val(255), S_Val(397), S_Val(66), S_Val(16), S_Val(11), "Extra Options (Raw Args)", "E8F3FD", "80889F", "414756")
    AddCustomGroupBox(S_Val(821), S_Val(177), S_Val(127), S_Val(144), S_Val(16), S_Val(11), "Video Info", "E8F3FD", "80889F", "414756")
    Gui,Font,% S_Font("s13 w600"),
    AddCustomGroupBox(S_Val(12), S_Val(341), S_Val(1136), S_Val(250), S_Val(16), S_Val(14), "Settings", "E8F3FD", "9BA5B0", "414756")
    Gui,Font,% S_Font("s11 w600"),
    AddCustomGroupBox(S_Val(12), S_Val(617), S_Val(1136), S_Val(64), S_Val(16), S_Val(11), "Custom CMD", "A5E7A5", "6FA46F", "414756")

; ボタンの追加: AddCustomBtn(変数名, オプション, ラベル, テキスト, 通常背景, 通常文字, ホバー背景, ホバー文字, 押下背景, 押下文字, 無効背景, 無効文字, 押下時Xずらし, 押下時Yずらし, GUI名, フォントオプション)
    AddCustomBtn("BtnSortOrder",     S_Opt("x214 y170 w15 h15"), "OnEditSortOrder",         "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s6"), "Segoe UI Symbol")
    AddCustomBtn("BtnFormatPresets", S_Opt("x523 y170 w15 h15"), "OnOpenFormatPresetsMenu", "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s6"), "Segoe UI Symbol")
    AddCustomBtn("BtnExtraPresets",  S_Opt("x629 y249 w15 h15"), "OnOpenExtraPresetsMenu",  "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s6"), "Segoe UI Symbol")
    AddCustomBtn("BtnPasteDrop",     S_Opt("x156 y10 w22 h30"),  "OnPasteDropdown",         "▼", "747D92", "FCFFF9", "8D96AC", "FCFFF8", "687083", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s8"), "Segoe UI Symbol")
    AddCustomBtn("BtnEditFields",    S_Opt("x917 y284 w19 h14"), "OnEditFieldsMenu",        "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s5"), "Segoe UI Symbol")
    AddCustomBtn("BtnCheck",     S_Opt("x1043 y16 w25 h25"), "OnCheck",          "@INFO",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnToolPaths", S_Opt("x1072 y16 w25 h25"), "OnOpenToolPaths",  "@FOLDER", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnMenu",      S_Opt("x1111 y16 w30 h25"), "OnOpenMainMenu",   "@MENU",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnCopyCMD",     S_Opt("x461 y601 w239 h24"), "OnCopyCMD",     "↓ Copy Current Settings to CMD", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s10"))
    AddCustomBtn("BtnEditRules",   S_Opt("x161 y381 w25 h25"),  "OnEditRules",   "@GEAR",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnEditAria2",   S_Opt("x837 y527 w25 h25"),  "OnEditAria2",   "@GEAR",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnPastePrefix", S_Opt("x602 y381 w25 h25"),  "OnPastePrefix", "@PASTE", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnPasteSuffix", S_Opt("x977 y381 w25 h25"),  "OnPasteSuffix", "@PASTE", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnClear",     S_Opt("x25 y10 w64 h30"),  "OnClear",         "Clear", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s11"))
    AddCustomBtn("BtnPaste",     S_Opt("x95 y10 w60 h30"),  "OnPaste",         "Paste", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s11"))
    AddCustomBtn("BtnDownload",   S_Opt("x961 y210 w135 h42"), "OnDownload",       "Download",    "EC8D1F", "FBFBFF", "ED9733", "FAFAFF", "D57F1C", "E4DCCC", "895212", "8F8F94", 1, 1, "1", S_Font("w600 s16"))
    AddCustomBtn("BtnStandard",   S_Opt("x834 y213 w102 h28"), "OnStandard",       "Standard",    "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s11"))
    AddCustomBtn("BtnAllFields",  S_Opt("x834 y251 w102 h28"), "OnAllFields",      "All Fields",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s11"))
    AddCustomBtn("BtnPreview",    S_Opt("x961 y261 w135 h30"), "OnPreview",        "Preview CMD", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", S_Font("w600 s11"))
    AddCustomBtn("BtnEdit",       S_Opt("x1064 y636 w28 h28"), "OnEdit",           "@EXPAND",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnDirSelect",    S_Opt("x550 y451 w25 h25"),  "DirSelect",    "@FOLDER", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnTmpDirSelect", S_Opt("x1101 y451 w25 h25"), "TmpDirSelect", "@FOLDER", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnRun", S_Opt("x1096 y633 w39 h33"), "OnRun", "@PLAY", "77B877", "F6F8F8", "89BF89", "FAFBFF", "70A770", "E7E7EC", "565C6F", "969C9D", 1, 1)

Gui, Font, % S_Font("w600 s10 c9BA5B0"), Segoe UI
Gui, Add, Text, % S_Opt("x187 y23 w520 h22") " vV_UrlCount hwndhUrlCount gCustomBtn_DummyClick BackgroundTrans", URLs: 0 / 0 lines
Gui, Add, Text, % S_Opt("x187 y23 w400 h22") " vV_PasteFeedback hwndhPasteFeedback BackgroundTrans Hidden",
    Gui,Font,% S_Font("s10 cE8F3FD w500"),
    Gui,Add,DropDownList,% S_Opt("x963 y16 w76") " vV_tool_version",yt-dlp`n`nFFmpeg`naria2c`nDeno`nGUI
    Gui,Add,DropDownList,% S_Opt("x30 y381 w129") " vV_filename_template gCheck_filename_template",Title Only`nTitle + ID`n`nTitle + Tech/Spec`nCustom (By Site)
    Gui,Add,ComboBox,% S_Opt("x192 y381 w63") " vV_title_limit",`n170`n`n
    Gui,Add,ComboBox,% S_Opt("x258 y381 w342") " vV_prefix hwndhComboPrefix gOnClearableComboChange",
    Gui,Add,ComboBox,% S_Opt("x633 y381 w342") " vV_suffix hwndhComboSuffix gOnClearableComboChange",
    Gui,Add,ComboBox,% S_Opt("x30 y451 w518") " vV_dl_dir",%DefaultDlDir%`n`n
    Gui,Add,ComboBox,% S_Opt("x581 y451 w518") " vV_tmp_dir",%DefaultDlDir%`n`n
    Gui,Add,ComboBox,% S_Opt("x30 y527 w336") " vV_referer gOnClearableComboChange",
    Gui,Add,DropDownList,% S_Opt("x370 y527 w88") " vV_cookies hwndhCookies",`n`nBrave`nChrome`nChromium`nEdge`nFirefox`nOpera`nSafari`nVivaldi`nWhale`ncookies.txt
    Gui,Add,ComboBox,% S_Opt("x461 y527 w54") " vV_fragments",`n`n4
    Gui,Add,DropDownList,% S_Opt("x767 y527 w68") " vV_aria2c gCheck_aria2c hwndhAria2Mode",Off`n`nAuto`nAlways
    Gui,Add,ComboBox,% S_Opt("x868 y527 w50") " vV_aria2c_split",`n`n4
    Gui,Add,DropDownList,% S_Opt("x965 y527 w143") " vV_window_behavior hwndhWindowBehavior",Auto Close`nKeep Open on Error`n`nAlways Keep Open
    Gui,Add,ComboBox,% S_Opt("x174 y638 w887") " vV_custom_cmd hwndhCombo2 gOnClearableComboChange",

    Gui,Font,w600 s9 cE8F3FD,Segoe UI
    Gui,Add,Checkbox,% S_Opt("x1013 y386") " vV_clear_affix hwndhChkClearAffix",Auto-Clear Both
    Gui,Add,Checkbox,% S_Opt("x571 y511") " Checked1 vV_keep_timestamp hwndhChkKeepTimestamp",Keep Timestamp
    Gui,Add,Checkbox,% S_Opt("x571 y531") " Checked1 vV_embed_chapters hwndhChkEmbedChapters",Embed Chapters
    Gui,Add,Checkbox,% S_Opt("x571 y551") " vV_embed_thumbnail hwndhChkEmbedThumbnail",Embed Thumbnail
    Gui,Add,Checkbox,% S_Opt("x571 y571") " Checked1 vV_extract_audio_only hwndhChkExtractAudioBox",Auto-Extract Audio (-x)
    Gui,Add,Checkbox,% S_Opt("x656 y433") " vV_same_dl_path gToggleTempPath hwndhChkSameDlPath",Same as Download Path
    Gui,Add,Checkbox,% S_Opt("x85 y509") " vV_same_video_url gToggleReferer hwndhChkSameVideoUrl",Same as Video URL
    Gui,Add,Checkbox,% S_Opt("x30 y562") " Checked1 vV_auto_retry hwndhChkAutoRetry",Auto Retry
    Gui,Add,Checkbox,% S_Opt("x127 y562") " Checked1 vV_no_playlist hwndhChkNoPlaylist",Single Video (No Playlist)
    Gui,Add,Checkbox,% S_Opt("x317 y562") " vV_first_video_only hwndhChkFirstVideoOnly",First Video Only
    Gui,Add,Checkbox,% S_Opt("x965 y562") " Checked1 vV_sequential hwndhChkSequential",Sequential (1 Window)

    Gui,Font,% S_Font("w600 s12.5"),
    Gui,Add,Text,% S_Opt("x12 y344 w1136 Center BackgroundTrans"),Filename
    Gui,Add,Text,% S_Opt("x12 y411 w1136 Center BackgroundTrans"),Directories
    Gui,Add,Text,% S_Opt("x171 y484"),Network && Connection
    Gui,Add,Text,% S_Opt("x571 y484"),Post-processing
    Gui,Add,Text,% S_Opt("x778 y484"),aria2c Settings
    Gui,Add,Text,% S_Opt("x958 y484"),Command Prompt

    Gui,Font,w600 s9 cE8F3FD,Segoe UI
    Gui,Add,Text,% S_Opt("x969 y0"),Tools && Paths
    Gui,Add,Text,% S_Opt("x1109 y0"),Menu
    Gui,Add,Text,% S_Opt("x78 y185"),Resolution
    Gui,Add,Text,% S_Opt("x158 y185"),FPS
    Gui,Add,Text,% S_Opt("x238 y185"),HDR
    Gui,Add,Text,% S_Opt("x318 y185"),File Size
    Gui,Add,Text,% S_Opt("x78 y228"),V-Codec
    Gui,Add,Text,% S_Opt("x78 y271"),A-Codec
    Gui,Add,Text,% S_Opt("x158 y228"),V-Bitrate
    Gui,Add,Text,% S_Opt("x238 y228"),V-Ext
    Gui,Add,Text,% S_Opt("x318 y228"),Protocol
    Gui,Add,Text,% S_Opt("x158 y271"),A-Bitrate
    Gui,Add,Text,% S_Opt("x238 y271"),A-Ext
    Gui,Add,Text,% S_Opt("x318 y271"),A-Lang
    Gui,Add,Text,% S_Opt("x32 y433"),Download Path
    Gui,Add,Text,% S_Opt("x583 y433"),Temp Path
    Gui,Add,Text,% S_Opt("x32 y363"),Filename Template
    Gui,Add,Text,% S_Opt("x192 y363"),Title Limit
    Gui,Add,Text,% S_Opt("x265 y363"),Prefix
    Gui,Add,Text,% S_Opt("x640 y363"),Suffix
    Gui,Add,Text,% S_Opt("x32 y509"),Referer
    Gui,Add,Text,% S_Opt("x372 y509"),Cookies
    Gui,Add,Text,% S_Opt("x463 y509"),Split (-N)
    Gui,Add,Text,% S_Opt("x769 y509"),Mode
    Gui,Add,Text,% S_Opt("x870 y509"),Split (-s)
    Gui,Add,Text,% S_Opt("x967 y509"),Window Behavior


    Gui,Font,% S_Font("w600 s10 cA5E7A5"),
    Gui,Add,Text,% S_Opt("x22 y640"),> yt-dlp [URLs above]

    targetBaseH := 694
    posSectionKey := "Main_Mini"
} Else {
    ; ==========================================================================
    ; 【標準表示モード】w1355 × h865（元の4K 100%レイアウト完全再現）
    ; ==========================================================================
    UiScale := 1.0

    Gui,Font,s11 cE9EEF4 w600,Segoe UI
Gui,Add,Edit,x12 y56 w1330 h164 -Wrap HScroll vV_Edit gCheckURLs

    Gui,Font,s11 w500,
    Gui,Add,DropDownList,x95 y275 w79 vV_res,`n`nMax`n8K`n4K`n1440p`n1080p`n~1080p`n720p`n~720p`n540p`n480p`n360p`n240p`n144p`nMin
    Gui,Add,DropDownList,x179 y275 w79 vV_fps,`n`nMax`n120fps`n60fps`n~60fps`n50fps`n30fps`n~30fps`n25fps`n24fps`nMin
    Gui,Add,DropDownList,x263 y275 w79 vV_hdr,`n`nMax`nDV`nHDR12`nHDR10+`nHDR10`nHLG`nSDR`nNo HDR`nMin
    Gui,Add,DropDownList,x347 y275 w79 vV_size,`n`nMax`n~10G`n~5G`n~2G`n~1G`n~500M`n~300M`n~100M`n~50M`n~25M`n~10M`nMin
    Gui,Add,DropDownList,x95 y320 w79 vV_vcodec,`n`nAV1`nVP9.2`nVP9`nHEVC`nH.264`nVP8`nProRes`nTheora`nMPEG-4`nNo AV1
    Gui,Add,DropDownList,x179 y320 w79 vV_vbr,`n`nMax`n~50M`n~30M`n~20M`n~10M`n~5M`n~3M`n~2M`n~1.5M`n~1M`n~500k`nMin
    Gui,Add,DropDownList,x263 y320 w79 vV_vext,`n`nMP4`nWebM`nMKV`nMOV`nFLV`nAVI`n3GP
    Gui,Add,DropDownList,x347 y320 w79 vV_proto,`n`nHTTPS`nDASH`nM3U8`nHTTP`nFTP`nRTMP`nRTSP`nNo M3U8
    Gui,Add,DropDownList,x95 y365 w79 vV_acodec,`n`nFLAC`nALAC`nWAV`nOpus`nAAC`nVorbis`nAC3`nEAC3`nDTS`nMP3
    Gui,Add,DropDownList,x179 y365 w79 vV_abr,`n`nMax`n~320k`n~256k`n~192k`n~160k`n~128k`n~96k`n~64k`n~48k`n~32k`nMin
    Gui,Add,DropDownList,x263 y365 w79 vV_aext,`n`nM4A`nWebM`nOpus`nFLAC`nWAV`nOGG`nMP3`nAAC
    Gui,Add,DropDownList,x347 y365 w79 vV_alang,`n`nOrig`nAr`nCs`nDa`nDe`nEl`nEn`nEs`nFi`nFr`nHe`nHi`nHu`nId`nIt`nJa`nKo`nMs`nNl`nNo`nPl`nPt`nPt-BR`nRo`nRu`nSv`nTh`nTl`nTr`nUk`nVi`nZh`nZh-Hans`nZh-Hant`nNo Orig
    Gui,Add,ComboBox,x467 y275 w483 vV_format gOnClearableComboChange hwndhComboFormat,
    Gui,Add,ComboBox,x467 y359 w483 vV_extra_options gOnClearableComboChange hwndhExtraOptions,

    Gui,Font,s12 w600,
    AddCustomGroupBox(80, 252, 360, 152, 20, 13, "Sort Priority (-S)", "E8F3FD", "80889F", "414756")
    AddCustomGroupBox(452, 252, 512, 68, 20, 13, "Format (-f)", "E8F3FD", "80889F", "414756")
    AddCustomGroupBox(452, 336, 512, 68, 20, 13, "Extra Options (Raw Args)", "E8F3FD", "80889F", "414756")
    AddCustomGroupBox(976, 252, 144, 152, 20, 13, "Video Info", "E8F3FD", "80889F", "414756")
    Gui,Font,s15 w600,
    AddCustomGroupBox(13, 437, 1328, 310, 20, 16,"Settings", "E8F3FD", "9BA5B0", "414756")
    Gui,Font,s13 w600,
    AddCustomGroupBox(13, 780, 1328, 71, 20, 13, "Custom CMD", "A5E7A5", "6FA46F", "414756")

    AddCustomBtn("BtnSortOrder",     "x240 y245 w16 h16",  "OnEditSortOrder",         "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s6", "Segoe UI Symbol")
    AddCustomBtn("BtnFormatPresets", "x569 y245 w16 h16",  "OnOpenFormatPresetsMenu", "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s6", "Segoe UI Symbol")
    AddCustomBtn("BtnExtraPresets",  "x679 y329 w16 h16",  "OnOpenExtraPresetsMenu",  "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s6", "Segoe UI Symbol")
    AddCustomBtn("BtnPasteDrop",     "x179 y15 w24 h33",   "OnPasteDropdown",         "▼", "747D92", "FCFFF9", "8D96AC", "FCFFF8", "687083", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s9", "Segoe UI Symbol")
    AddCustomBtn("BtnEditFields",    "x1084 y367 w21 h16", "OnEditFieldsMenu",        "▼", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s6", "Segoe UI Symbol")
    AddCustomBtn("BtnCheck",     "x1227 y20 w28 h28", "OnCheck",          "@INFO",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnToolPaths", "x1259 y20 w28 h28", "OnOpenToolPaths",  "@FOLDER", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnMenu",     "x1302 y20 w32 h28" , "OnOpenMainMenu",   "@MENU",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnCopyCMD",     "x542 y761 w271 h25", "OnCopyCMD",     "↓ Copy Current Settings to CMD", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s11")
    AddCustomBtn("BtnEditRules",   "x186 y490 w28 h28",  "OnEditRules",   "@GEAR",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnEditAria2",   "x980 y664 w28 h28",  "OnEditAria2",   "@GEAR",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnPastePrefix", "x705 y490 w28 h28",  "OnPastePrefix", "@PASTE", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnPasteSuffix", "x1156 y490 w28 h28", "OnPasteSuffix", "@PASTE", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnClear",     "x35 y15 w70 h33",  "OnClear",         "Clear", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s12")
    AddCustomBtn("BtnPaste",     "x112 y15 w66 h33", "OnPaste",         "Paste", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s12")
    AddCustomBtn("BtnDownload",   "x1132 y287 w145 h46", "OnDownload",       "Download",    "EC8D1F", "FBFBFF", "ED9733", "FAFAFF", "D57F1C", "E4DCCC", "895212", "8F8F94", 1, 1, "1", "w600 s18")
    AddCustomBtn("BtnStandard",   "x991 y289 w115 h31",  "OnStandard",       "Standard",    "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s12")
    AddCustomBtn("BtnAllFields",  "x991 y331 w115 h31",  "OnAllFields",      "All Fields",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s12")
    AddCustomBtn("BtnPreview",    "x1132 y343 w145 h32", "OnPreview",        "Preview CMD", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "1", "w600 s12")
    AddCustomBtn("BtnEdit",       "x1249 y802 w30 h30",  "OnEdit",           "@EXPAND",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnDirSelect",    "x648 y575 w28 h28",  "DirSelect",    "@FOLDER", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnTmpDirSelect", "x1291 y575 w28 h28", "TmpDirSelect", "@FOLDER", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1)
    AddCustomBtn("BtnRun", "x1283 y798 w44 h37", "OnRun", "@PLAY", "77B877", "F6F8F8", "89BF89", "FAFBFF", "70A770", "E7E7EC", "565C6F", "969C9D", 1, 1)

Gui, Font, w600 s11 c9BA5B0, Segoe UI
Gui, Add, Text, x214 y29 w600 h24 vV_UrlCount hwndhUrlCount gCustomBtn_DummyClick BackgroundTrans, URLs: 0 / 0 lines
Gui, Add, Text, x214 y29 w500 h24 vV_PasteFeedback hwndhPasteFeedback BackgroundTrans Hidden,
    Gui,Font,s11 cE8F3FD w500,
    Gui,Add,DropDownList,x1141 y20 w82 vV_tool_version,yt-dlp`n`nFFmpeg`naria2c`nDeno`nGUI
    Gui,Add,DropDownList,x40 y490 w144 vV_filename_template gCheck_filename_template,Title Only`nTitle + ID`n`nTitle + Tech/Spec`nCustom (By Site)
    Gui,Add,ComboBox,x221 y490 w65 vV_title_limit,`n170`n`n
    Gui,Add,ComboBox,x289 y490 w414 vV_prefix hwndhComboPrefix gOnClearableComboChange,
    Gui,Add,ComboBox,x740 y490 w414 vV_suffix hwndhComboSuffix gOnClearableComboChange,
    Gui,Add,ComboBox,x40 y575 w606 vV_dl_dir,%DefaultDlDir%`n`n
    Gui,Add,ComboBox,x683 y575 w606 vV_tmp_dir,%DefaultDlDir%`n`n
    Gui,Add,ComboBox,x40 y664 w407 vV_referer gOnClearableComboChange,
    Gui,Add,DropDownList,x451 y664 w93 vV_cookies hwndhCookies,`n`nBrave`nChrome`nChromium`nEdge`nFirefox`nOpera`nSafari`nVivaldi`nWhale`ncookies.txt
    Gui,Add,ComboBox,x547 y664 w58 vV_fragments,`n`n4
    Gui,Add,DropDownList,x906 y664 w72 vV_aria2c gCheck_aria2c hwndhAria2Mode,Off`n`nAuto`nAlways
    Gui,Add,ComboBox,x1015 y664 w54 vV_aria2c_split,`n`n4
    Gui,Add,DropDownList,x1139 y664 w156 vV_window_behavior hwndhWindowBehavior,Auto Close`nKeep Open on Error`n`nAlways Keep Open
    Gui,Add,ComboBox,x191 y803 w1055 vV_custom_cmd hwndhCombo2 gOnClearableComboChange,

    Gui,Font,w600 s10,
    Gui,Add,Checkbox,x1195 y496 vV_clear_affix hwndhChkClearAffix,Auto-Clear Both
    Gui,Add,Checkbox,x670 y648 Checked1 vV_keep_timestamp hwndhChkKeepTimestamp,Keep Timestamp
    Gui,Add,Checkbox,x670 y670 Checked1 vV_embed_chapters hwndhChkEmbedChapters,Embed Chapters
    Gui,Add,Checkbox,x670 y692 vV_embed_thumbnail hwndhChkEmbedThumbnail,Embed Thumbnail
    Gui,Add,Checkbox,x670 y714 Checked1 vV_extract_audio_only hwndhChkExtractAudioBox,Auto-Extract Audio (-x)
    Gui,Add,Checkbox,x758 y555 vV_same_dl_path gToggleTempPath hwndhChkSameDlPath,Same as Download Path
    Gui,Add,Checkbox,x94 y644 vV_same_video_url gToggleReferer hwndhChkSameVideoUrl,Same as Video URL
    Gui,Add,Checkbox,x42 y704 Checked1 vV_auto_retry hwndhChkAutoRetry,Auto Retry
    Gui,Add,Checkbox,x150 y704 Checked1 vV_no_playlist hwndhChkNoPlaylist,Single Video (No Playlist)
    Gui,Add,Checkbox,x357 y704 vV_first_video_only hwndhChkFirstVideoOnly,First Video Only
    Gui,Add,Checkbox,x1139 y704 Checked1 vV_sequential hwndhChkSequential,Sequential (1 Window)

    Gui,Font,w600 s15,
    Gui,Add,Text,x13 y445 w1328 Center BackgroundTrans,Filename
    Gui,Add,Text,x13 y527 w1328 Center BackgroundTrans,Directories
    Gui,Add,Text,x228 y614,Network && Connection
    Gui,Add,Text,x670 y614,Post-processing
    Gui,Add,Text,x914 y614,aria2c Settings
    Gui,Add,Text,x1130 y614,Command Prompt

    Gui,Font,w600 s9 cE8F3FD,
    Gui,Add,Text,x1148 y2,Tools && Paths
    Gui,Add,Text,x1300 y2,Menu
    Gui,Add,Text,x97 y259,Resolution
    Gui,Add,Text,x181 y259,FPS
    Gui,Add,Text,x265 y259,HDR
    Gui,Add,Text,x349 y259,File Size
    Gui,Add,Text,x97 y304,V-Codec
    Gui,Add,Text,x97 y349,A-Codec
    Gui,Add,Text,x181 y304,V-Bitrate
    Gui,Add,Text,x265 y304,V-Ext
    Gui,Add,Text,x349 y304,Protocol
    Gui,Add,Text,x181 y349,A-Bitrate
    Gui,Add,Text,x265 y349,A-Ext
    Gui,Add,Text,x349 y349,A-Lang
    Gui,Add,Text,x42 y557,Download Path
    Gui,Add,Text,x685 y557,Temp Path
    Gui,Add,Text,x42 y472,Filename Template
    Gui,Add,Text,x221 y472,Title Limit
    Gui,Add,Text,x295 y472,Prefix
    Gui,Add,Text,x746 y472,Suffix
    Gui,Add,Text,x42 y646,Referer
    Gui,Add,Text,x453 y646,Cookies
    Gui,Add,Text,x550 y646,Split (-N)
    Gui,Add,Text,x908 y646,Mode
    Gui,Add,Text,x1017 y646,Split (-s)
    Gui,Add,Text,x1141 y646,Window Behavior

    Gui,Font,w600 s11 cA5E7A5,
    Gui,Add,Text,x23 y805,> yt-dlp [URLs above]

    targetBaseH := 865
    posSectionKey := "Main"
}

;SetComboCueBanner(hComboFormat,"Format selector (e.g., bv*+ba/b, ba, 137+140)...")
;SetComboCueBanner(hExtraOptions,"Additional yt-dlp options (e.g., --write-subs)...")
;SetComboCueBanner(hComboPrefix,"Filename prefix...")
;SetComboCueBanner(hComboSuffix,"Filename suffix...")
SetComboCueBanner(hCombo2,"Custom arguments (ignores all settings above)...")

ClearableCombos := [ "V_format", "V_extra_options", "V_custom_cmd", "V_prefix", "V_suffix", "V_referer" ]
For idx, comboVar in ClearableCombos
    SetupComboClearBtn(comboVar)

NumericCombos := ["V_title_limit", "V_fragments", "V_aria2c_split"]
For idx, comboVar in NumericCombos
    SetupNumericCombo(comboVar)

RegisterCustomTooltip(hUrlCount, "Rule Matches", "", 540, 120, "BottomRight", 250)
; --- 各ボタンへの独自ツールチップ登録 ---
RegisterBtnTooltip("BtnSortOrder",    "Sort Priority (-S) Presets && Order", "Select, save, or customize the priority order of -S parameters.", 395, 80, "TopRight")
RegisterBtnTooltip("BtnFormatPresets", "Format (-f) Presets", "Select, save, or manage format selector presets.", 320, 80, "TopRight")
RegisterBtnTooltip("BtnExtraPresets",  "Extra Options Presets", "Select, save, or manage extra yt-dlp argument presets.", 365, 80, "TopRight")
RegisterBtnTooltip("BtnCheck",        "Version Information", "Displays version details and file path for the selected tool.", 375, 80, "BottomLeft", 1000)
RegisterBtnTooltip("BtnToolPaths",    "External Tool Paths", "Configure custom executable paths for yt-dlp, FFmpeg, aria2c, and Deno.", 395, 97, "BottomLeft", 1000)
RegisterBtnTooltip("BtnMenu",         "Menu", "Opens the application menu.", 200, 80, "BottomLeft", 1000)

RegisterBtnTooltip("BtnClear",        "Clear URLs", "Clears all text in the URL input box.", 239, 80, "BottomRight", 1000)
RegisterBtnTooltip("BtnPaste",        "Paste URLs", "Pastes clipboard URLs using the active Paste Options.`n(Applies to Ctrl+V, right-click Paste, and all D&&D inputs.`nHold Ctrl+Shift with V, Paste, or D&&D to invert Replace/Append mode.)", 448, 115, "BottomRight", 1000)
RegisterBtnTooltip("BtnPasteDrop",    "Paste && Input Options", "Configure Auto-Normalize URLs, Remove Duplicates,`nand Append Mode (applies to Paste, Ctrl+V, and file/folder drop).", 422, 97, "BottomRight", 1000)

RegisterBtnTooltip("BtnStandard",     "Standard Video Info", "Fetches available formats and basic metadata (standard_fields.conf).", 299, 97, "TopLeft", 1000)
RegisterBtnTooltip("BtnAllFields",    "All Video Info Fields", "Fetches all available metadata fields from yt-dlp (all_fields.conf).", 280, 97, "TopLeft", 1000)
RegisterBtnTooltip("BtnEditFields",   "Edit Info Templates", "Edit standard_fields.conf or all_fields.conf.", 281, 80, "TopLeft")
RegisterBtnTooltip("BtnDownload",     "Start Download", "Starts downloading all valid URLs above with the current settings.`n(Shortcut: Ctrl+Enter in URL box)", 414, 97, "TopLeft", 1000)
RegisterBtnTooltip("BtnPreview",      "Preview Command (Ctrl+Shift+C)", "Previews the exact yt-dlp command lines without executing them.", 320, 97, "TopLeft", 1000)

RegisterBtnTooltip("BtnEditRules",    "Site-Specific Rules", "Configure custom filename templates per site using RegEx.", 375, 80, "TopRight")
RegisterBtnTooltip("BtnPastePrefix",  "Paste Prefix", "Pastes clipboard text into the Prefix field (newlines become spaces).", 270, 97, "TopRight", 1000)
RegisterBtnTooltip("BtnPasteSuffix",  "Paste Suffix", "Pastes clipboard text into the Suffix field (newlines become spaces).", 270, 97, "TopLeft", 1000)
RegisterBtnTooltip("BtnDirSelect",    "Select Download Folder", "Browse for the destination folder (-P home:).`n(Ctrl+Click to open folder in Explorer.)", 300, 97, "TopRight", 1000)
RegisterBtnTooltip("BtnTmpDirSelect", "Select Temp Folder", "Browse for the temporary download folder (-P temp:).`n(Ctrl+Click to open folder in Explorer.)", 351, 97, "TopLeft", 1000)
RegisterBtnTooltip("BtnEditAria2",    "aria2c Excluded Sites", "Configure sites where aria2c should be skipped in Auto mode.", 261, 97, "TopLeft")

RegisterBtnTooltip("BtnCopyCMD",      "Copy Settings to CMD", "Converts current GUI settings into raw arguments in Custom CMD.", 256, 97, "TopRight")
RegisterBtnTooltip("BtnEdit",         "Edit Custom CMD", "Opens a larger multi-line editor for Custom CMD arguments.", 246, 97, "TopLeft")
RegisterBtnTooltip("BtnRun",          "Run Custom CMD", "Executes yt-dlp using only the Custom CMD arguments (ignores settings above).", 358, 97, "TopLeft", 1000)

Gosub, RegisterCheckboxTooltips
Gosub, LoadSettings
Gosub, InitPasteMenu
UpdatePasteBtnAppearance()
Gosub, ToggleTempPath
Gosub, ToggleReferer
Gosub, CheckUrls
Gosub, Check_aria2c
Gosub, Check_filename_template

UpdateAllComboClearBtns()

mainH := S_Val(targetBaseH)
mainOpts := GetWindowShowOpts(posSectionKey, 0, mainH)
mainOpts := RegExReplace(mainOpts, "\bw\d+\s*", "")
mainOpts := RegExReplace(mainOpts, "\bh\d+", "h" mainH)

; 1. 新しいメインGUIを非表示(Hide)のまま構築・座標確定させる
Gui, 1:Show, %mainOpts% Hide, GAWA Downloader
ApplyWindowPos("1", posSectionKey, true)

; 2. テキスト・カウントを非表示のうちに復元
GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
HookUrlEditPaste(hMainEdit)
RegisterUrlEditOleDrop(hMainEdit)
if (Saved_V_Edit != "") {
    GuiControl, 1:, V_Edit, %Saved_V_Edit%
    Saved_V_Edit := ""
}
Gosub, CheckURLs

; 3. OSのウィンドウ出現アニメーションを一時無効化して即座に表示し、直後に元に戻す
Gui, 1:+LastFound
hNewMain := WinExist()
DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hNewMain, "UInt", 3, "Int*", 1, "UInt", 4)
Gui, 1:Show
DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hNewMain, "UInt", 3, "Int*", 0, "UInt", 4)

; 4. ウィンドウ表示によるOS標準の全選択(DLGC_HASSETSEL)を上書きし、元のカーソル・選択位置とフォーカスを復元
if (Saved_HadFocus) {
    GuiControl, 1:Focus, V_Edit
    Saved_HadFocus := false
}
if (Saved_SelStart != "" && Saved_SelEnd != "") {
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", Saved_SelStart, "Ptr", Saved_SelEnd) ; EM_SETSEL
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B7, "Ptr", 0, "Ptr", 0) ; EM_SCROLLCARET
    Saved_SelStart := "", Saved_SelEnd := ""
} else {
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", -1, "Ptr", -1)
}
return

; ==============================================================================
; 標準表示（Std） ↔ ミニ表示（Mini）の即時切り替えハンドラ
; ==============================================================================
OnToggleViewMode:
    Gui, 1:Submit, NoHide
    SetPasteFeedback("")
    Saved_V_Edit := V_Edit
    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    Saved_HadFocus := (DllCall("GetFocus", "Ptr") = hMainEdit) ; 切り替え前にV_Editへフォーカスがあったか記録
    VarSetCapacity(selStart, 4, 0), VarSetCapacity(selEnd, 4, 0)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B0, "Ptr", &selStart, "Ptr", &selEnd) ; EM_GETSEL
    Saved_SelStart := NumGet(selStart, 0, "UInt")
    Saved_SelEnd   := NumGet(selEnd, 0, "UInt")

    SaveWindowPos("1", (ViewMode = "Mini") ? "Main_Mini" : "Main")
    Gosub, SaveSettings
    ViewMode := (ViewMode = "Mini") ? "Standard" : "Mini"
    IniWrite, %ViewMode%, %IniFile%, Controls, ViewMode
    Gosub, BuildMainGui
return

CheckURLs:
GuiControlGet, CurrentText,, V_Edit
GuiControlGet, curTemplate,, V_filename_template

; 1. 有効URL数をカウント（配列にも保持）
urlList := Fu_extract_URL()
urlCount := 0
validUrls := []
if (urlList != "") {
    Loop, Parse, urlList, `n, `r
    {
        u := Trim(A_LoopField)
        if (u != "") {
            urlCount++
            validUrls.Push(u)
        }
    }
}

; 2. 入力欄の総行数をカウント（改行のみの空行は除外し、スペース等はカウント）
totalLines := 0
if (CurrentText != "") {
    Loop, Parse, CurrentText, `n, `r
    {
        if (A_LoopField != "")
            totalLines++
    }
}

; 3. 左側（URLカウント）の文字色・フォント設定（0件＝グレー / 1件以上＝緑色）
If (ViewMode = "Mini")
    Gui, 1:Font, % S_Font("w600 s10 " . (urlCount > 0 ? "cA5E7A5" : "c9BA5B0")), Segoe UI
Else
    Gui, 1:Font, % "w600 s11 " . (urlCount > 0 ? "cA5E7A5" : "c9BA5B0"), Segoe UI
GuiControl, 1:Font, V_UrlCount

; 6. 右側（フィードバック文字列）の文字色をエラー時はグレー、通常時は緑にして独立表示・点滅
fbColor := PasteFeedbackIsError ? "c9BA5B0" : "cA5E7A5"
If (ViewMode = "Mini")
    Gui, 1:Font, % S_Font("w600 s10 " . fbColor), Segoe UI
Else
    Gui, 1:Font, % "w600 s11 " . fbColor, Segoe UI
GuiControl, 1:Font, V_PasteFeedback

; 4. 表示テキストの組み立て（Custom (By Site) かつ URL 1件以上のときのみマッチ数を追記）
statusText := "URLs: " . urlCount . " / " . totalLines . " lines"
if (curTemplate = "Custom (By Site)" && urlCount > 0) {
    matchCount := 0
    For _, u in validUrls {
        For _, rule in SiteRulesList {
            if (!rule.Enabled || rule.Pattern = "" || rule.Pattern = ".*")
                continue
            if RegExMatch(u, "i)" . rule.Pattern) {
                matchCount++
                break
            }
        }
    }
    statusText .= "  |  Rule Matches: " . matchCount . " / " . urlCount
}

GuiControl, 1:, V_UrlCount, %statusText%

; 5. 左側の実テキスト幅を計測して配置し、右隣にフィードバックを独立表示
GuiControlGet, hUrlCtrl, 1:Hwnd, V_UrlCount
GuiControlGet, urlPos, 1:Pos, V_UrlCount
maxW := (ViewMode = "Mini") ? S_Val(750) : 900
newW := Min(maxW, MeasureTextWidth(hUrlCtrl, statusText) + 8)
GuiControl, 1:Move, V_UrlCount, w%newW%

if (PasteFeedbackText != "" && !PasteFeedbackFlashHidden) {
    fbX := urlPosX + newW + (ViewMode = "Mini" ? S_Val(8) : 10)
    fbW := Max(10, maxW - newW)
    GuiControl, 1:, V_PasteFeedback, %PasteFeedbackText%
    GuiControl, 1:Move, V_PasteFeedback, x%fbX% y%urlPosY% w%fbW%
    GuiControl, 1:Show, V_PasteFeedback
} else {
    GuiControl, 1:Hide, V_PasteFeedback
}

If RegExMatch(CurrentText,"`aim)^https?://"){
	SetCustomBtnEnable("BtnStandard",1)
	SetCustomBtnEnable("BtnAllFields",1)
	SetCustomBtnEnable("BtnDownload",1)
}else{
	SetCustomBtnEnable("BtnStandard",0)
	SetCustomBtnEnable("BtnAllFields",0)
	SetCustomBtnEnable("BtnDownload",0)
}

If !RegExMatch(CurrentText,"^$"){
	SetCustomBtnEnable("BtnClear",1)
}else{
	SetCustomBtnEnable("BtnClear",0)
}
return

SetPasteFeedback(msg, durationMs := "", isError := false) {
    global PasteFeedbackText, PasteFeedbackIsError, PasteFeedbackFlashHidden, PasteFeedbackBlinkCount, PasteBlinkMaxCount

    ; === フィードバック表示・点滅の一括設定 ===
    normalDuration := 2500  ; 通常メッセージの表示時間（ミリ秒）
    errorDuration  := 1700  ; エラーメッセージが消えるまでの合計時間（点滅時間を含む・ミリ秒）
    blinkTimes     := 4     ; エラー時の点滅回数（回）
    blinkInterval  := 55   ; 点滅の切り替え間隔（ミリ秒）
    ; ==========================================

    if (durationMs = "")
        durationMs := isError ? errorDuration : normalDuration

    PasteFeedbackText        := msg
    PasteFeedbackIsError     := isError
    PasteFeedbackFlashHidden := false
    PasteFeedbackBlinkCount  := 0
    PasteBlinkMaxCount       := blinkTimes * 2

    SetTimer, ClearPasteFeedback, Off
    SetTimer, BlinkPasteFeedback, Off

    if (msg != "") {
        SetTimer, ClearPasteFeedback, % "-" durationMs
        if (isError && PasteBlinkMaxCount > 0)
            SetTimer, BlinkPasteFeedback, %blinkInterval%
    }
    Gosub, CheckURLs
}

BlinkPasteFeedback:
    PasteFeedbackBlinkCount++
    if (PasteFeedbackBlinkCount >= PasteBlinkMaxCount) {
        PasteFeedbackFlashHidden := false
        SetTimer, BlinkPasteFeedback, Off
        Gosub, CheckURLs
        return
    }
    PasteFeedbackFlashHidden := !PasteFeedbackFlashHidden
    Gosub, CheckURLs
return

ClearPasteFeedback:
    SetTimer, BlinkPasteFeedback, Off
    PasteFeedbackText        := ""
    PasteFeedbackIsError     := false
    PasteFeedbackFlashHidden := false
    PasteFeedbackBlinkCount  := 0
    Gosub, CheckURLs
return

InitPasteMenu:
try Menu, PasteOptMenu, DeleteAll
Menu, PasteOptMenu, Add, Auto-Normalize URLs,          TogglePasteOpt
Menu, PasteOptMenu, Add, Remove Duplicates,            TogglePasteOpt
Menu, PasteOptMenu, Add ; 区切り線
Menu, PasteOptMenu, Add, Append Mode (Keep Existing),  TogglePasteOpt
Menu, PasteOptMenu, Add ; 区切り線
Menu, PasteOptMenu, Add, Normalize Existing Now,       OnNormalizeExisting

If (Opt_ParseURL)
	Menu, PasteOptMenu, Check, Auto-Normalize URLs
If (Opt_Deduplicate)
	Menu, PasteOptMenu, Check, Remove Duplicates
If (Opt_Append)
	Menu, PasteOptMenu, Check, Append Mode (Keep Existing)
return

OnPasteDropdown:
    ShowPopupMenuUnderCtrl("1", "BtnPaste_TXT", "PasteOptMenu")
return

TogglePasteOpt:
If (A_ThisMenuItem = "Auto-Normalize URLs") {
	Opt_ParseURL := Opt_ParseURL ? 0 : 1
	Menu, PasteOptMenu, % (Opt_ParseURL ? "Check" : "Uncheck"), Auto-Normalize URLs
} Else If (A_ThisMenuItem = "Remove Duplicates") {
	Opt_Deduplicate := Opt_Deduplicate ? 0 : 1
	Menu, PasteOptMenu, % (Opt_Deduplicate ? "Check" : "Uncheck"), Remove Duplicates
} Else If (A_ThisMenuItem = "Append Mode (Keep Existing)") {
	Opt_Append := Opt_Append ? 0 : 1
	Menu, PasteOptMenu, % (Opt_Append ? "Check" : "Uncheck"), Append Mode (Keep Existing)
	UpdatePasteBtnAppearance()
}
Gosub, SaveSettings
return

; すでにテキストボックス内にあるURLを後から手動で正規化・重複したい場合用
OnNormalizeExisting:
    GuiControlGet, outV_Edit,, V_Edit
    If (Trim(outV_Edit, " `t`r`n") = "") {
        SetPasteFeedback("(URL list is empty)", , true)
        return
    }
    normalizedCurrent := RegExReplace(outV_Edit, "\R", "`r`n")
    fixed := Fu_ProcessURLs(normalizedCurrent, 1, 1)
    if (normalizedCurrent == fixed) {
        SetPasteFeedback("(No changes)")
        return
    }
    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", 0, "Ptr", -1) ; EM_SETSEL (全選択)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00C2, "Ptr", 1, "Str", fixed) ; EM_REPLACESEL (Undo履歴保持)
    SetPasteFeedback("(Normalized)")
return

OnClear:
    SetPasteFeedback("")
    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", 0, "Ptr", -1) ; EM_SETSEL (全選択)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00C2, "Ptr", 1, "Str", "") ; EM_REPLACESEL (Undo履歴保持で空文字置換)
    Gosub, CheckUrls
return

OnPaste:
    Gui, 1:Submit, NoHide
    invertMode := (GetKeyState("Ctrl", "P") && GetKeyState("Shift", "P"))
    origAppend := Opt_Append
    if (invertMode)
        Opt_Append := Opt_Append ? 0 : 1
    ApplyInputUrlsText(Clipboard, "(Clipboard is empty)", "(No valid URLs in clipboard)")
    Opt_Append := origAppend
return


ApplyInputUrlsText(rawInput, emptyMsg := "(Input is empty)", noUrlMsg := "(No valid URLs found)") {
    global Opt_ParseURL, Opt_Deduplicate, Opt_Append

If RegExMatch(rawInput, "^[\s　]*$") {
    SetPasteFeedback(emptyMsg, , true)
    return
}


    doParse  := (Opt_ParseURL = 1) ? 1 : 0
    doDedupe := (Opt_Deduplicate = 1) ? 1 : 0
    doAppend := (Opt_Append = 1) ? 1 : 0

    pastedText := rawInput
    noDedupeCount := 0
    Loop, Parse, pastedText, `n, `r
    {
        if (Trim(A_LoopField, " `t　") != "")
            noDedupeCount++
    }

    If (doParse || doDedupe) {
        pastedText := Fu_ProcessURLs(pastedText, doParse, doDedupe)
    } Else {
        pastedText := Trim(pastedText, " `t`r`n")
        pastedText := RegExReplace(pastedText, "\R", "`r`n")
    }

    If (pastedText = "") {
        SetPasteFeedback(noUrlMsg, , true)
        return
    }

    parsedCount := 0
    Loop, Parse, pastedText, `n, `r
    {
        if (Trim(A_LoopField, " `t　") != "")
            parsedCount++
    }
    dupSkipped := (doDedupe && noDedupeCount > parsedCount) ? (noDedupeCount - parsedCount) : 0

    GuiControlGet, outV_Edit, 1:, V_Edit
    outV_Edit := RegExReplace(outV_Edit, "\R", "`r`n")
    trimmedExisting := RTrim(outV_Edit, " `t`r`n")

    If (doAppend && trimmedExisting != "") {
        addedCount := 0
        If (doDedupe) {
            existingMap := {}
            Loop, Parse, trimmedExisting, `n, `r
            {
                line := Trim(A_LoopField, " `t　")
                if (line != "")
                    existingMap[line] := true
            }

            filteredPaste := ""
            Loop, Parse, pastedText, `n, `r
            {
                u := Trim(A_LoopField, " `t　")
                if (u != "") {
                    if (!existingMap.HasKey(u)) {
                        filteredPaste .= (filteredPaste = "" ? "" : "`r`n") . u
                        existingMap[u] := true
                        addedCount++
                    } else {
                        dupSkipped++
                    }
                }
            }
            pastedText := filteredPaste
            If (pastedText = "") {
                SetPasteFeedback("(No changes: " . dupSkipped . " duplicate" . (dupSkipped > 1 ? "s" : "") . ")")
                return
            }
        } else {
            addedCount := parsedCount
        }
        TargetText := trimmedExisting . "`r`n" . pastedText
        msg := "(+" . addedCount . " added" . (dupSkipped > 0 ? ", " . dupSkipped . " duplicate" . (dupSkipped > 1 ? "s" : "") . " skipped" : "") . ")"
    } Else {
        if (outV_Edit == pastedText) {
            SetPasteFeedback("(No changes)")
            return
        }
        TargetText := pastedText
        msg := "(Replaced: " . parsedCount . " line" . (parsedCount > 1 ? "s" : "") . (dupSkipped > 0 ? ", " . dupSkipped . " duplicate" . (dupSkipped > 1 ? "s" : "") . " removed" : "") . ")"
    }

    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", 0, "Ptr", -1) ; EM_SETSEL (全選択)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00C2, "Ptr", 1, "Str", TargetText) ; EM_REPLACESEL (Undo履歴保持)
    SetPasteFeedback(msg)
}

OnEditRules:
    ShowSiteRulesWindow()
return

OnStandard:
ytdlpExe := GetYtdlpExeOrWarn()
if (ytdlpExe = "")
	return
cookieCheck := CheckCookiesOrConfirm()
if (!cookieCheck)
	return
SkipCookiesOnce := (cookieCheck = "SKIP")
StandardFields := GetStandardFieldsConfig()
no_dir_check:=1
list:=Fu_extract_URL()
Fu_options()
Count:=""
Loop,Parse,list,`n,`r
	{
	Count++
	}

If(V_sequential){
merge:=""
Loop,Parse,list,`n,`r
	{
	Fu_options_per_URL()
	cleanDispCmd := RegExReplace(x ytdlpExe x " " x A_LoopField x " " prm_options_print " " prm_options_per_URL_print " " StandardFields," +(-{1,2}[a-zA-Z0-9])"," $1")
	histOpt := BuildHistoryPrintArg("Video Info", A_LoopField, "Standard", cleanDispCmd)
	prm := EscapeForBatch(cleanDispCmd " " histOpt)
	If(A_Index=1){
		merge.="@echo off`r`nsetlocal DisableDelayedExpansion`r`nchcp 65001 > nul`r`ntitle Video Info Fetching... (" A_Index "/" Count ")  - GAWA Downloader`r`necho " A_Index "/" Count "`r`n" prm
		continue
		}
	merge.="`r`necho(`r`ntitle Video Info Fetching... (" A_Index "/" Count ")  - GAWA Downloader`r`necho " A_Index "/" Count "`r`n" prm
	}
	merge.="`r`ntitle Video Info - GAWA Downloader`r`n(goto) 2>nul & del ""%~f0"""
	tmpBat := CreateTempBatPath()
	FileDelete, %tmpBat%
	FileAppend, %merge%, %tmpBat%, UTF-8-RAW
	Run, %ComSpec% /k "%tmpBat%"
}else{
Loop,parse,list,`n,`r
	{
	Fu_options_per_URL()
	cleanDispCmd := RegExReplace(x A_LoopField x " " prm_options_print " " prm_options_per_URL_print " " StandardFields," +(-{1,2}[a-zA-Z0-9])"," $1")
	histOpt := BuildHistoryPrintArg("Video Info", A_LoopField, "Standard", x ytdlpExe x " " cleanDispCmd)
	prm := cleanDispCmd " " histOpt
	run,%ComSpec% /k "title Video Info Fetching... - GAWA Downloader && "%ytdlpExe%" %prm% && title Video Info - GAWA Downloader"
	}
}
return

OnAllFields:
ytdlpExe := GetYtdlpExeOrWarn()
if (ytdlpExe = "")
	return
cookieCheck := CheckCookiesOrConfirm()
if (!cookieCheck)
	return
SkipCookiesOnce := (cookieCheck = "SKIP")
AllFields := GetAllFieldsConfig()
no_dir_check:=1
list:=Fu_extract_URL()
Fu_options()
Count:=""
Loop,Parse,list,`n,`r
	{
	Count++
	}

If(V_sequential){
merge:=""
Loop,Parse,list,`n,`r
	{
	Fu_options_per_URL()
	cleanDispCmd := RegExReplace(x ytdlpExe x " " x A_LoopField x " " prm_options_print " " prm_options_per_URL_print " " AllFields," +(-{1,2}[a-zA-Z0-9])"," $1")
	histOpt := BuildHistoryPrintArg("Video Info", A_LoopField, "All Fields", cleanDispCmd)
	prm := EscapeForBatch(cleanDispCmd " " histOpt)
	If(A_Index=1){
		merge.="@echo off`r`nsetlocal DisableDelayedExpansion`r`nchcp 65001 > nul`r`ntitle Video Info Fetching... (" A_Index "/" Count ")  - GAWA Downloader`r`necho " A_Index "/" Count "`r`n" prm
		continue
		}
	merge.="`r`necho(`r`ntitle Video Info Fetching... (" A_Index "/" Count ")  - GAWA Downloader`r`necho " A_Index "/" Count "`r`n" prm
	}
	merge.="`r`ntitle Video Info - GAWA Downloader`r`n(goto) 2>nul & del ""%~f0"""
	tmpBat := CreateTempBatPath()
	FileDelete, %tmpBat%
	FileAppend, %merge%, %tmpBat%, UTF-8-RAW
	Run, %ComSpec% /k "%tmpBat%"
}else{
Loop,parse,list,`n,`r
	{
	Fu_options_per_URL()
	cleanDispCmd := RegExReplace(x A_LoopField x " " prm_options_print " " prm_options_per_URL_print " " AllFields," +(-{1,2}[a-zA-Z0-9])"," $1")
	histOpt := BuildHistoryPrintArg("Video Info", A_LoopField, "All Fields", x ytdlpExe x " " cleanDispCmd)
	prm := cleanDispCmd " " histOpt
	run,%ComSpec% /k "title Video Info Fetching... - GAWA Downloader && "%ytdlpExe%" %prm% && title Video Info - GAWA Downloader"
	}
}
return

OnDownload:
Gui,Submit,NoHide
ytdlpExe := GetYtdlpExeOrWarn()
if (ytdlpExe = "")
	return
if (!CheckAria2cOrConfirm())
	return
cookieCheck := CheckCookiesOrConfirm()
if (!cookieCheck)
	return
SkipCookiesOnce := (cookieCheck = "SKIP")
list:=Fu_extract_URL()
If(list="")
	return
Fu_choice_parameters()
Fu_options()
Count:=""
Loop,Parse,list,`n,`r
	{
	Count++
	}

If(V_sequential){
merge:=""
Loop,Parse,list,`n,`r
	{
	Fu_aria2c_options()
	Fu_options_per_URL()
	seq_title := "--console-title --progress-template ""download-title:Downloading... (" A_Index "/" Count ") | %(progress._percent_str)s | %(progress._speed_str)s | ETA: %(progress._eta_str)s | %(info.title)s.%(info.ext)s - GAWA Downloader"""
	cleanDispCmd := RegExReplace(x ytdlpExe x " " x A_LoopField x " " aria2c " " parameters " " prm_options " " prm_options_per_URL,""" +-",""" -")
	cleanDispCmd := StrReplace(cleanDispCmd,console_title,seq_title)

	; 最初からタイトル進捗オプションを含まない prm_options_per_URL_clean で履歴用コマンドを構築
	dispCmdForHist := Trim(RegExReplace(x ytdlpExe x " " x A_LoopField x " " aria2c " " parameters " " prm_options " " prm_options_per_URL_clean, "\s{2,}", " "))
	histOpt := BuildHistoryPrintArg("Download", A_LoopField, V_dl_dir, dispCmdForHist)
	prm := EscapeForBatch(cleanDispCmd " " histOpt)

	If(A_Index=1){
		merge.="@echo off`r`nsetlocal DisableDelayedExpansion`r`nchcp 65001 > nul`r`nset ERROR=0`r`ntitle Downloading... (" A_Index "/" Count ") - GAWA Downloader`r`necho 1/" Count "`r`n" prm "`r`nif %errorlevel% neq 0 (`r`nset ERROR=1`r`n)"
		continue
		}
	merge.="`r`necho(`r`ntitle Downloading... (" A_Index "/" Count ") - GAWA Downloader`r`necho " A_Index "/" Count "`r`n" prm "`r`nif %errorlevel% neq 0 (`r`nset ERROR=1`r`n)"
	}
	If(V_window_behavior="Always Keep Open")
		merge.="`r`ntitle Download Done - GAWA Downloader`r`npause"
	else If(V_window_behavior="Keep Open on Error")
		merge.="`r`nif %ERROR% neq 0 (`r`ntitle Download Error - GAWA Downloader`r`npause`r`n)"
	merge.="`r`n(goto) 2>nul & del ""%~f0"""
	tmpBat := CreateTempBatPath()
	FileDelete, %tmpBat%
	FileAppend, %merge%, %tmpBat%, UTF-8-RAW
	Run, %ComSpec% /c "%tmpBat%"
}else{
	Loop,parse,list,`n,`r
		{
		Fu_aria2c_options()
		Fu_options_per_URL()
		ind_title := "--console-title --progress-template ""download-title:Downloading... | %(progress._percent_str)s | %(progress._speed_str)s | ETA: %(progress._eta_str)s | %(info.title)s.%(info.ext)s - GAWA Downloader"""
		cleanDispCmd := RegExReplace(x A_LoopField x " " aria2c " " parameters " " prm_options " " prm_options_per_URL,""" +-",""" -")
		cleanDispCmd := StrReplace(cleanDispCmd,console_title,ind_title)

		; 最初からタイトル進捗オプションを含まない prm_options_per_URL_clean で履歴用コマンドを構築
		dispCmdForHist := Trim(RegExReplace(x ytdlpExe x " " x A_LoopField x " " aria2c " " parameters " " prm_options " " prm_options_per_URL_clean, "\s{2,}", " "))
		histOpt := BuildHistoryPrintArg("Download", A_LoopField, V_dl_dir, dispCmdForHist)
		prm := cleanDispCmd " " histOpt

		If(V_window_behavior="Always Keep Open")
			Run, %ComSpec% /k "title Downloading... - GAWA Downloader && "%ytdlpExe%" %prm% && title Download Done - GAWA Downloader"
		else If(V_window_behavior="Keep Open on Error")
			Run, %ComSpec% /c "title Downloading... - GAWA Downloader && "%ytdlpExe%" %prm% || (title Download Error - GAWA Downloader && pause)"
		else
			Run, %ComSpec% /c "title Downloading... - GAWA Downloader && "%ytdlpExe%" %prm%"
		}
}
AddComboHistory("V_format",V_format)
AddComboHistory("V_extra_options", Fu_NormalizeCliChars(V_extra_options))
AddComboHistory("V_prefix",V_prefix)
AddComboHistory("V_suffix",V_suffix)
AddComboHistory("V_referer",V_referer)
AddComboHistory("V_dl_dir",V_dl_dir)
AddComboHistory("V_tmp_dir",V_tmp_dir)
If RegExMatch(V_fragments,"^[\s　]*([0-9]+)[\s　]*$",m)
	AddComboHistory("V_fragments",m1)
If RegExMatch(V_aria2c_split,"^[\s　]*([0-9]+)[\s　]*$",m)
	AddComboHistory("V_aria2c_split",m1)
If RegExMatch(V_title_limit,"^[\s　]*([0-9]+)[\s　]*$",m)
	AddComboHistory("V_title_limit",m1)
If(V_clear_affix=1){
	GuiControl,Text,V_prefix,
	GuiControl,Text,V_suffix,
	}
UpdateAllComboClearBtns()
return

OnPreview:
Gui, Submit, NoHide
no_dir_check := 1
Fu_choice_parameters()
Fu_options()
list := Fu_extract_URL()
merge := ""
ytdlpExe := ResolveToolPath("yt-dlp.exe", Path_ytdlp)
ytdlpCmd := (ytdlpExe != "") ? x ytdlpExe x : "yt-dlp"

If(list=""){
	Gui, 1:+OwnDialogs
	MsgBox,1,Preview CMD, No URLs found.`nProceed without URLs?
	IfMsgBox, Cancel
		return
	else {
		Fu_aria2c_options()
		Fu_options_per_URL()
		merge := RegExReplace(ytdlpCmd " " aria2c " " parameters " " prm_options " " prm_options_per_URL, " +(-{1,2}[a-zA-Z0-9])", " $1")
	}
} else {
	Loop, Parse, list, `n, `r
	{
		Fu_aria2c_options()
		Fu_options_per_URL()
		prm := RegExReplace(ytdlpCmd " " x A_LoopField x " " aria2c " " parameters " " prm_options " " prm_options_per_URL, " +(-{1,2}[a-zA-Z0-9])", " $1")
		merge .= prm "`r`n"
	}
	merge := RTrim(merge, "`r`n")
}

ShowCmdPreviewWindow(merge)
return



OnPastePrefix:
If RegExMatch(Clipboard,"^[\s　]*$")
	return
ClipBoard:=RegExReplace(ClipBoard,"\R+"," ")
GuiControl,Text,V_prefix,%ClipBoard%
UpdateAllComboClearBtns()
return

OnPasteSuffix:
If RegExMatch(Clipboard,"^[\s　]*$")
	return
ClipBoard:=RegExReplace(ClipBoard,"\R+"," ")
GuiControl,Text,V_suffix,%ClipBoard%
UpdateAllComboClearBtns()
return


OnCopyCMD:
Gui,Submit,NoHide
no_dir_check:=1
Fu_choice_parameters()
Fu_options()
list:=Fu_extract_URL()
If(list=""){
	Gui, 1:+OwnDialogs
	MsgBox,1,Copy Current Settings to CMD,No URLs found.`nProceed without URLs?
	IfMsgBox,Cancel
		return
	else{
		Fu_aria2c_options()
		Fu_options_per_URL()
		prm:=RegExReplace(aria2c " " parameters " " prm_options " " prm_options_per_URL_clean," +(-{1,2}[a-zA-Z0-9])"," $1")
		}
}else{
	Loop,Parse,list,`n,`r
		{
		Fu_aria2c_options()
		Fu_options_per_URL()
		prm:=RegExReplace(aria2c " " parameters " " prm_options " " prm_options_per_URL_clean," +(-{1,2}[a-zA-Z0-9])"," $1")
		break
		}
	}
GuiControl,Text,V_custom_cmd,%prm%
UpdateAllComboClearBtns()
return

OnEdit:
Gui, Submit, NoHide
ShowParamEditWindow(V_custom_cmd)
return

OnRun:
Gui,Submit,NoHide
ytdlpExe := GetYtdlpExeOrWarn()
if (ytdlpExe = "")
	return
list:=Fu_extract_URL()
clean_custom_cmd := Fu_NormalizeCliChars(V_custom_cmd)

; 履歴記録用に --console-title と --progress-template "..." を除去した文字列を作成
hist_custom_cmd := RegExReplace(clean_custom_cmd, "(?:^|\s)--console-title\b", "")
hist_custom_cmd := RegExReplace(hist_custom_cmd, "(?:^|\s)--progress-template\s+(?:""[^""]*""|\S+)", "")
hist_custom_cmd := Trim(RegExReplace(hist_custom_cmd, "\s{2,}", " "))

If(list=""){
	Gui, 1:+OwnDialogs
	MsgBox,1,Custom CMD,No URLs found.`nProceed without URLs?
	IfMsgBox,Cancel
		return
	else{
		histOpt := BuildHistoryPrintArg("Custom CMD", "(No URL)", hist_custom_cmd, x ytdlpExe x " " hist_custom_cmd)
		cmd_args := Trim(clean_custom_cmd " " histOpt)
		If(V_window_behavior="Always Keep Open")
			Run, %ComSpec% /k "title Running... - GAWA Downloader && "%ytdlpExe%" %cmd_args% && title Command Done - GAWA Downloader"
		else If(V_window_behavior="Keep Open on Error")
			Run, %ComSpec% /c "title Running... - GAWA Downloader && "%ytdlpExe%" %cmd_args% || (title Command Error - GAWA Downloader && pause)"
		else
			Run, %ComSpec% /c "title Running... - GAWA Downloader && "%ytdlpExe%" %cmd_args%"
		AddComboHistory("V_custom_cmd", Trim(clean_custom_cmd))
		return
		}
	}

Count:=""
Loop,Parse,list,`n,`r
	{
	Count++
	}
merge:=""
If(V_sequential){
Loop,Parse,list,`n,`r
	{
	cleanDispCmd := Trim(x ytdlpExe x " " x A_LoopField x " " clean_custom_cmd)
	histDispCmd  := Trim(x ytdlpExe x " " x A_LoopField x " " hist_custom_cmd)
	histOpt := BuildHistoryPrintArg("Custom CMD", A_LoopField, hist_custom_cmd, histDispCmd)
	run_prm:=EscapeForBatch(cleanDispCmd " " histOpt)
	If(A_Index=1){
		merge.="@echo off`r`nsetlocal DisableDelayedExpansion`r`nchcp 65001 > nul`r`nset ERROR=0`r`ntitle Running... (" A_Index "/" Count ") - GAWA Downloader`r`necho 1/" Count "`r`n" run_prm "`r`nif %errorlevel% neq 0 (`r`nset ERROR=1`r`n)"
		continue
		}
	merge.="`r`necho(`r`ntitle Running... (" A_Index "/" Count ") - GAWA Downloader`r`necho " A_Index "/" Count "`r`n" run_prm "`r`nif %errorlevel% neq 0 (`r`nset ERROR=1`r`n)"
	}
	If(V_window_behavior="Always Keep Open")
		merge.="`r`ntitle Command Done - GAWA Downloader`r`npause"
	else If(V_window_behavior="Keep Open on Error")
	merge.="`r`nif %ERROR% neq 0 (`r`ntitle Command Error - GAWA Downloader`r`npause`r`n)"
	merge.="`r`n(goto) 2>nul & del ""%~f0"""
	tmpBat := CreateTempBatPath()
	FileDelete, %tmpBat%
	FileAppend, %merge%, %tmpBat%, UTF-8-RAW
	Run, %ComSpec% /c "%tmpBat%"
}else{
	Loop,parse,list,`n,`r
		{
		cleanDispCmd := Trim(x A_LoopField x " " clean_custom_cmd)
		histDispCmd  := Trim(x ytdlpExe x " " x A_LoopField x " " hist_custom_cmd)
		histOpt := BuildHistoryPrintArg("Custom CMD", A_LoopField, hist_custom_cmd, histDispCmd)
		run_prm := cleanDispCmd " " histOpt
		If(V_window_behavior="Always Keep Open")
			Run, %ComSpec% /k "title Running... - GAWA Downloader && "%ytdlpExe%" %run_prm% && title Command Done - GAWA Downloader"
		else If(V_window_behavior="Keep Open on Error")
			Run, %ComSpec% /c "title Running... - GAWA Downloader && "%ytdlpExe%" %run_prm% || (title Command Error - GAWA Downloader && pause)"
		else
			Run, %ComSpec% /c "title Running... - GAWA Downloader && "%ytdlpExe%" %run_prm%"
		}
}
AddComboHistory("V_custom_cmd", Trim(clean_custom_cmd))
return

OnOpenMainMenu:
    try Menu, MainAppMenu, DeleteAll
    Menu, MainAppMenu, Add, History...,         OnOpenDownloadHistory
    Menu, MainAppMenu, Add, Open Data Folder,   OnOpenDataFolder
    Menu, MainAppMenu, Add
    Menu, MainAppMenu, Add, Mini UI Mode,       OnToggleViewMode
    If (ViewMode = "Mini")
        Menu, MainAppMenu, Check, Mini UI Mode
    ShowPopupMenuUnderCtrl("1", "BtnMenu_TXT", "MainAppMenu", true)
return

OnOpenDownloadHistory:
    ShowDownloadHistoryWindow()
return

; ==============================================================================
; yt-dlp の --print-to-file 引数を生成する関数（動画タイトル自動記録用）
; ==============================================================================
BuildHistoryPrintArg(mode, url, info, fullCmd) {
    global HistoryFile, x
    TrimHistoryFileIfNeeded()
    FormatTime, ts, , yyyy-MM-dd HH:mm:ss

    cleanUrl  := EscapeHistoryField(url)
    cleanInfo := EscapeHistoryField(info)
    cleanCmd  := EscapeHistoryField(fullCmd)

    ; Date / Mode / Site / Uploader / Channel / Title / URL / Info / FullCmd（計9列）
    tpl := ts "`t" mode "`t%(extractor_key,extractor,webpage_url_domain)s`t%(uploader|)s`t%(channel|)s`t%(title)s`t" cleanUrl "`t" cleanInfo "`t" cleanCmd
    return "--print-to-file " x tpl x " " x HistoryFile x
}

EscapeHistoryField(str) {
    str := RegExReplace(str, "[\t\r\n]+", " ")
    str := StrReplace(str, "%", "__PCT__")
    str := StrReplace(str, """", "__QUOT__")
    return str
}

UnescapeHistoryField(str, legacyQuoteFallback := false) {
    str := StrReplace(str, "__PCT__", "%")
    str := StrReplace(str, "__QUOT__", """")
    ; 旧フォーマットで保存されたデータ（％ や '）の復元互換用
    if (legacyQuoteFallback && InStr(str, "％")) {
        str := StrReplace(str, "％", "%")
        str := StrReplace(str, "'", """")
    } else {
        str := StrReplace(str, "％", "%")
    }
    return str
}

; ==============================================================================
; 最大保存件数を超えた古い履歴をファイルから自動削除する関数
; ==============================================================================
TrimHistoryFileIfNeeded() {
    global HistoryFile, MaxHistoryItems
    if (!FileExist(HistoryFile) || MaxHistoryItems <= 0)
        return

    FileRead, rawHist, *P65001 %HistoryFile%
    lines := []
    Loop, Parse, rawHist, `n, `r
    {
        if (Trim(A_LoopField) != "")
            lines.Push(A_LoopField)
    }

    ; これから1件追記されるため (MaxHistoryItems - 1) 件までに切り詰める
    keepMax := MaxHistoryItems - 1
    if (lines.Length() > keepMax) {
        startIdx := lines.Length() - keepMax + 1
        newOut := ""
        Loop, %keepMax% {
            newOut .= lines[startIdx + A_Index - 1] "`r`n"
        }
        FileDelete, %HistoryFile%
        FileAppend, %newOut%, %HistoryFile%, UTF-8-RAW
    }
}

; ==============================================================================
; ダウンロード履歴閲覧・管理サブGUI（9列構成・コマンド全文プレビュー＆拡大対応）
; ==============================================================================
ShowDownloadHistoryWindow() {
    global
    HideAllCustomTooltips()
    Gui, 1:+Disabled
    ; 編集用の一時配列に読み込む
    Gosub, LoadHistoryRecordsFromFile
    IsHistCmdFormatted := false

    Gui, DlHistory:New, +Owner1 +Resize +MinSize890x520 +LabelDlHistoryGui +Delimiter`n, Execution History
    Gui, DlHistory:Color, 414756, 272C3A
    ; 上部 Mode絞り込み（左端） ＆ 検索フィルタ（右隣） ＆ 最大件数設定
    Gui, DlHistory:Font, s10 bold cE8F3FD, Segoe UI
    Gui, DlHistory:Add, Text, vLbl_HistMode x15 y16, Mode:
    Gui, DlHistory:Font, s10.5 normal cF3F8FE, Segoe UI
    Gui, DlHistory:Add, DropDownList, vV_HistModeFilter gOnHistoryFilter x58 y12 w115 Choose1, All`nDownload`nVideo Info`nCustom CMD

    Gui, DlHistory:Font, s10 bold cE8F3FD, Segoe UI
    Gui, DlHistory:Add, Text, vLbl_HistSearch x185 y16, Filter:
    Gui, DlHistory:Font, s11 normal cF3F8FE, Segoe UI
    Gui, DlHistory:Add, Edit, vV_HistSearch gOnHistoryFilter x226 y12 w318 h26

    Gui, DlHistory:Font, s10 bold cE8F3FD, Segoe UI
    Gui, DlHistory:Add, Text, vLbl_HistMax x555 y16, Max Items:
    Gui, DlHistory:Font, s11 normal cF3F8FE, Segoe UI
    Gui, DlHistory:Add, Edit, vV_HistMaxItems Number Limit5 x628 y12 w65 h26, %MaxHistoryItems%

    Gui, DlHistory:Font, s10 bold c9BA5B0, Segoe UI
    Gui, DlHistory:Add, Text, vLbl_HistCount x710 y16 w245 Right,

    ; 履歴一覧 ListView（9列構成：Full Command カラムを廃止し、下部プレビューへ集約）
    Gui, DlHistory:Font, s10.5 normal cF3F8FE, Segoe UI
    Gui, DlHistory:Add, ListView, vV_HistLV hwndhHistLV gOnHistorySelect x15 y46 w940 h325 AltSubmit Background434958 cF3F8FE, Date / Time`nMode`nSite`nUploader`nChannel`nVideo Title`nURL`nFolder / Custom Args`nNo.
    RegisterZebraListView(hHistLV)

    ; 1. カラム幅の復元（9列分・旧10列データからの移行時はデフォルト幅を適用）
    defaultColW := [130, 75, 85, 110, 110, 195, 185, 145, 50]
    IniRead, savedColStr, %IniFile%, HistoryUI, ColWidths, ERROR
    savedCols := (savedColStr != "ERROR" && savedColStr != "") ? StrSplit(savedColStr, "|") : []
    useSaved := (savedCols.Length() = 9)
    Loop, 9 {
        w := (useSaved && savedCols[A_Index] != "" && savedCols[A_Index] >= 10) ? (savedCols[A_Index] + 0) : defaultColW[A_Index]
        LV_ModifyCol(A_Index, w)
    }
    LV_ModifyCol(9, "Integer") ; No.列を数値ソート・右寄せに設定

    ; 2. カラム並び順の復元（LVM_SETCOLUMNORDERARRAY = 0x103A）
    ; 内部インデックス: 0:Date/Time, 1:Mode, 2:Site, 3:Uploader, 4:Channel, 5:Title, 6:URL, 7:Info, 8:No.
    defaultOrderStr := "8|0|1|2|5|6|3|4|7"
    IniRead, savedOrderStr, %IniFile%, HistoryUI, ColOrder, ERROR
    targetOrderStr := (savedOrderStr != "ERROR" && savedOrderStr != "") ? savedOrderStr : defaultOrderStr

    savedOrder := StrSplit(targetOrderStr, "|")
    if (savedOrder.Length() = 9) {
        VarSetCapacity(ordArr, 36, 0)
        validOrder := true
        Loop, 9 {
            idxVal := savedOrder[A_Index] + 0
            if (idxVal < 0 || idxVal >= 9) {
                validOrder := false
                break
            }
            NumPut(idxVal, ordArr, (A_Index - 1) * 4, "Int")
        }
        if (validOrder)
            DllCall("SendMessage", "Ptr", hHistLV, "UInt", 0x103A, "Ptr", 9, "Ptr", &ordArr)
    }

    ; 3. 前回のソート状態（列番号・昇順/降順）を復元
    IniRead, savedSortCol,  %IniFile%, HistoryUI, SortCol,  0
    IniRead, savedSortDesc, %IniFile%, HistoryUI, SortDesc, 0
    HistLastSortCol := (savedSortCol >= 1 && savedSortCol <= 9) ? (savedSortCol + 0) : 0
    HistSortDesc    := (savedSortDesc = 1) ? true : false

    PopulateHistoryListView("", "All")

    ; --- 選択行の Full Command プレビュー欄（ラベルのすぐ右隣に拡大ボタンのみ配置） ---
    Gui, DlHistory:Font, s9.5 bold cE8F3FD, Segoe UI
    Gui, DlHistory:Add, Text, vLbl_HistCmdPreview x15 y380 w198, Full Command (Selected Row):
    AddCustomBtn("BtnHistCmdExpand", "x218 y376 w27 h22", "HistoryExpandCmdView", "@EXPAND", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory")

    Gui, DlHistory:Font, s10 normal cE9EEF4, Consolas
    Gui, DlHistory:Add, Edit, vV_HistCmdPreview hwndH_sub_gui x15 y402 w940 h78 ReadOnly -WantReturn -Wrap HScroll,
    SetEditCueBanner(H_sub_gui, "Select a row above to inspect the full command...")

    ; 下部アクションボタン
    AddCustomBtn("BtnHistAddUrl",   "x15 y492 w95 h34",   "HistoryAddUrlToMain",   "Add URL",       "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s11 w600")
    AddCustomBtn("BtnHistCopyUrl",  "x117 y492 w90 h34",  "HistoryCopyUrl",        "Copy URL",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s11 w600")
    AddCustomBtn("BtnHistCopyCmd",  "x214 y492 w95 h34",  "HistoryCopyCmd",        "Copy CMD",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s11 w600")
    AddCustomBtn("BtnHistOpenDir",  "x316 y492 w105 h34", "HistoryOpenFolder",     "Open Folder",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s11 w600")
    AddCustomBtn("BtnHistDelRow",   "x428 y492 w75 h34",  "HistoryDeleteSelected", "Delete",        "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s11 w600")
    AddCustomBtn("BtnHistRefresh",  "x510 y492 w36 h34",  "HistoryReloadFromFile", "@REFRESH",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory")
    AddCustomBtn("BtnHistClearAll", "x645 y492 w100 h34", "HistoryClearAll",       "Clear All",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s11 w600")
    AddCustomBtn("BtnHistOk",       "x755 y492 w95 h34",  "HistorySaveAndClose",   "OK",            "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s12 w600")
    AddCustomBtn("BtnHistCancel",   "x860 y492 w95 h34",  "DlHistoryGuiClose",     "Cancel",        "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "DlHistory", "s12 w600")

    RegisterBtnTooltip("BtnHistCmdExpand", "Expand Command View", "Opens the selected command(s) in a large resizable viewer window.", 430, 80, "TopRight", 600)
    RegisterBtnTooltip("BtnHistDelRow",    "Delete Selected (Del)", "Removes the selected item(s) from the list.`nChanges are saved and applied when you close the window with OK.", 435, 97, "TopRight", 600)
    RegisterBtnTooltip("BtnHistRefresh",   "Refresh History (F5)", "Reloads the latest execution history from history.tsv.", 345, 80, "TopRight", 600)
    RegisterBtnTooltip("BtnHistClearAll",  "Clear All History", "Clears all items from the list.`nChanges are saved and applied when you close the window with OK.", 440, 97, "TopLeft", 600)

    UpdateHistoryActionBtns()

    showOpts := GetWindowShowOpts("DlHistory", 970, 542)
    Gui, DlHistory:Show, %showOpts%
    ApplyWindowPos("DlHistory", "DlHistory")
    return

DlHistoryGuiSize:
    If (A_EventInfo = 1)
        return
    lvW     := A_GuiWidth - 30
    prevH   := 78
    lvH     := Max(120, A_GuiHeight - 136 - prevH)
    lblCmdY := 46 + lvH + 9
    fmtBtnY := 46 + lvH + 5
    prevY   := 46 + lvH + 31
    btnY    := A_GuiHeight - 50

    ; 左側(x226) と 右側(Max Items + Showing = 426px) を除いた幅を検索欄に割り当て
    searchW := Max(120, A_GuiWidth - 652)
    maxLblX := 226 + searchW + 11
    maxEdX  := maxLblX + 73

    GuiControl, DlHistory:MoveDraw, V_HistSearch,   % "w" searchW
    GuiControl, DlHistory:MoveDraw, Lbl_HistMax,    % "x" maxLblX
    GuiControl, DlHistory:MoveDraw, V_HistMaxItems, % "x" maxEdX
    GuiControl, DlHistory:MoveDraw, Lbl_HistCount,  % "x" (A_GuiWidth - 260)
    GuiControl, DlHistory:Move,     V_HistLV,       % "w" lvW " h" lvH

    GuiControl, DlHistory:MoveDraw, Lbl_HistCmdPreview, % "y" lblCmdY
    MoveCustomBtn("BtnHistCmdExpand", 218, fmtBtnY)
    GuiControl, DlHistory:MoveDraw, V_HistCmdPreview,   % "y" prevY " w" lvW " h" prevH

    MoveCustomBtn("BtnHistAddUrl",   15,  btnY)
    MoveCustomBtn("BtnHistCopyUrl",  117, btnY)
    MoveCustomBtn("BtnHistCopyCmd",  214, btnY)
    MoveCustomBtn("BtnHistOpenDir",  316, btnY)
    MoveCustomBtn("BtnHistDelRow",   428, btnY)
    MoveCustomBtn("BtnHistRefresh",  510, btnY)
    MoveCustomBtn("BtnHistClearAll", A_GuiWidth - 325, btnY)
    MoveCustomBtn("BtnHistOk",       A_GuiWidth - 215, btnY)
    MoveCustomBtn("BtnHistCancel",   A_GuiWidth - 110, btnY)
return

OnHistoryFilter:
    Gui, DlHistory:Submit, NoHide
    PopulateHistoryListView(Trim(V_HistSearch), V_HistModeFilter)
    UpdateHistoryActionBtns()
return

OnHistorySelect:
    UpdateHistoryActionBtns()
    if (A_GuiEvent = "DoubleClick")
        Gosub, HistoryAddUrlToMain
    else if (A_GuiEvent = "ColClick") {
        Gui, DlHistory:Default
        Gui, DlHistory:ListView, V_HistLV
        clickedCol := A_EventInfo
        if (HistLastSortCol = clickedCol) {
            HistSortDesc := !HistSortDesc
        } else {
            HistLastSortCol := clickedCol
            HistSortDesc := false
        }
        sortOpt := HistSortDesc ? "SortDesc" : "Sort"
        if (clickedCol = 9)
            sortOpt .= " Integer"
        LV_ModifyCol(clickedCol, sortOpt)
        UpdateHistorySortHeader(HistLastSortCol, HistSortDesc)
    }
return

HistoryExpandCmdView:
    GuiControlGet, curCmdTxt, DlHistory:, V_HistCmdPreview
    if (Trim(curCmdTxt) = "")
        return
    ShowCmdPreviewWindowFromHistory(curCmdTxt)
return

HistoryAddUrlToMain:
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    urlsToAdd := ""
    addedCnt := 0
    row := 0
    Loop {
        row := LV_GetNext(row)
        if (!row)
            break
        LV_GetText(origIdx, row, 9)
        idx := origIdx + 0
        selUrl := (idx >= 1 && idx <= TempHistoryRecords.Length()) ? TempHistoryRecords[idx].Url : ""
        if (selUrl != "" && selUrl != "(No URL)") {
            urlsToAdd .= (urlsToAdd = "" ? "" : "`r`n") . selUrl
            addedCnt++
        }
    }
    if (urlsToAdd = "")
        return

    GuiControlGet, curEdit, 1:, V_Edit
    curEdit := RTrim(curEdit, " `t`r`n")
    newEdit := (curEdit != "") ? (curEdit "`r`n" urlsToAdd) : urlsToAdd
    GuiControl, 1:, V_Edit, %newEdit%

    Gui, 1:Default
    Gosub, CheckURLs
    Gui, DlHistory:Default

    ToolTip, % addedCnt . " URL(s) added to main input box."
    SetTimer, RemoveHistToolTip, -1500
return

HistoryCopyUrl:
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    outUrls := ""
    cnt := 0
    row := 0
    Loop {
        row := LV_GetNext(row)
        if (!row)
            break
        LV_GetText(origIdx, row, 9)
        idx := origIdx + 0
        selUrl := (idx >= 1 && idx <= TempHistoryRecords.Length()) ? TempHistoryRecords[idx].Url : ""
        if (selUrl != "" && selUrl != "(No URL)") {
            outUrls .= (outUrls = "" ? "" : "`r`n") . selUrl
            cnt++
        }
    }
    if (outUrls != "") {
        Clipboard := outUrls
        ToolTip, % cnt . " URL(s) copied to clipboard."
        SetTimer, RemoveHistToolTip, -1500
    }
return

HistoryCopyCmd:
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    outCmds := ""
    cnt := 0
    row := 0
    Loop {
        row := LV_GetNext(row)
        if (!row)
            break
        LV_GetText(origIdx, row, 9)
        idx := origIdx + 0
        selCmd := (idx >= 1 && idx <= TempHistoryRecords.Length()) ? TempHistoryRecords[idx].Cmd : ""
        if (selCmd != "") {
            outCmds .= (outCmds = "" ? "" : "`r`n") . selCmd
            cnt++
        }
    }
    if (outCmds != "") {
        Clipboard := outCmds
        ToolTip, % cnt . " command(s) copied to clipboard."
        SetTimer, RemoveHistToolTip, -1500
    }
return

HistoryOpenFolder:
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    row := LV_GetNext(0)
    if (row <= 0)
        return
    LV_GetText(origIdx, row, 9)
    idx := origIdx + 0
    if (idx >= 1 && idx <= TempHistoryRecords.Length()) {
        selMode := TempHistoryRecords[idx].Mode
        selInfo := TempHistoryRecords[idx].Info
    } else {
        selMode := "", selInfo := ""
    }
    if (selMode = "Download" && selInfo != "" && FileExist(selInfo)) {
        Run, explorer.exe "%selInfo%"
    } else {
        Gui, DlHistory:+OwnDialogs
        MsgBox, 48, Folder Not Available, The folder does not exist or this entry was run via Custom CMD.
    }
return

HistoryDeleteSelected:
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    firstSelRow := LV_GetNext(0)
    if (firstSelRow <= 0)
        return

    idxList := ""
    row := 0
    Loop {
        row := LV_GetNext(row)
        if (!row)
            break
        LV_GetText(origIdx, row, 9)
        if (origIdx != "")
            idxList .= (idxList = "" ? "" : "`n") . (origIdx + 0)
    }
    Sort, idxList, N R
    Loop, Parse, idxList, `n
    {
        delIdx := A_LoopField + 0
        if (delIdx >= 1 && delIdx <= TempHistoryRecords.Length())
            TempHistoryRecords.RemoveAt(delIdx)
    }

    Gui, DlHistory:Submit, NoHide
    PopulateHistoryListView(Trim(V_HistSearch), V_HistModeFilter)

    cnt := LV_GetCount()
    if (cnt > 0) {
        nextRow := (firstSelRow > cnt) ? cnt : firstSelRow
        LV_Modify(nextRow, "Select Focus Vis")
    }
    UpdateHistoryActionBtns()
return

HistoryClearAll:
    TempHistoryRecords := []
    GuiControl, DlHistory:Choose, V_HistModeFilter, 1
    GuiControl, DlHistory:, V_HistSearch,
    PopulateHistoryListView("", "All")
    UpdateHistoryActionBtns()
return

HistorySaveAndClose:
    Gui, DlHistory:Submit, NoHide
    newMax := RegExMatch(Trim(V_HistMaxItems), "^\d+$") ? (Trim(V_HistMaxItems) + 0) : 500
    MaxHistoryItems := newMax
    IniWrite, %MaxHistoryItems%, %IniFile%, Controls, MaxHistoryItems

    if (MaxHistoryItems > 0 && TempHistoryRecords.Length() > MaxHistoryItems) {
        cutCount := TempHistoryRecords.Length() - MaxHistoryItems
        Loop, %cutCount%
            TempHistoryRecords.RemoveAt(1)
    }

    FileDelete, %HistoryFile%
    if (TempHistoryRecords.Length() > 0) {
        outLines := ""
        For _, rec in TempHistoryRecords {
            t   := RegExReplace(rec.Time,     "[\t\r\n]+", " ")
            m   := RegExReplace(rec.Mode,     "[\t\r\n]+", " ")
            s   := RegExReplace(rec.Site,     "[\t\r\n]+", " ")
            up  := RegExReplace(rec.Uploader, "[\t\r\n]+", " ")
            ch  := RegExReplace(rec.Channel,  "[\t\r\n]+", " ")
            ttl := RegExReplace(rec.Title,    "[\t\r\n]+", " ")
            u   := EscapeHistoryField(rec.Url)
            i   := EscapeHistoryField(rec.Info)
            c   := EscapeHistoryField(rec.Cmd)
            outLines .= t "`t" m "`t" s "`t" up "`t" ch "`t" ttl "`t" u "`t" i "`t" c "`r`n"
        }
        FileAppend, %outLines%, %HistoryFile%, UTF-8-RAW
    }

    Gosub, DlHistoryGuiClose
return

RemoveHistToolTip:
    ToolTip
return

HistoryReloadFromFile:
    Gui, DlHistory:Submit, NoHide
    Gosub, LoadHistoryRecordsFromFile
    PopulateHistoryListView(Trim(V_HistSearch), V_HistModeFilter)
    UpdateHistoryActionBtns()
    ToolTip, History reloaded.
    SetTimer, RemoveHistToolTip, -1200
return

LoadHistoryRecordsFromFile:
    TempHistoryRecords := []
    if FileExist(HistoryFile) {
        FileRead, rawHist, *P65001 %HistoryFile%
        Loop, Parse, rawHist, `n, `r
        {
            if (Trim(A_LoopField) = "")
                continue
            cols := StrSplit(A_LoopField, "`t")
            if (cols.Length() >= 9) {
                isLegacy := !InStr(cols[9], "__QUOT__")
                TempHistoryRecords.Push({ Time:     cols[1]
                                        , Mode:     cols[2]
                                        , Site:     cols[3]
                                        , Uploader: cols[4]
                                        , Channel:  cols[5]
                                        , Title:    cols[6]
                                        , Url:      UnescapeHistoryField(cols[7], false)
                                        , Info:     UnescapeHistoryField(cols[8], isLegacy)
                                        , Cmd:      UnescapeHistoryField(cols[9], isLegacy) })
            } else if (cols.Length() = 7) {
                isLegacy := !InStr(cols[7], "__QUOT__")
                TempHistoryRecords.Push({ Time:     cols[1]
                                        , Mode:     cols[2]
                                        , Site:     cols[3]
                                        , Uploader: ""
                                        , Channel:  ""
                                        , Title:    cols[4]
                                        , Url:      UnescapeHistoryField(cols[5], false)
                                        , Info:     UnescapeHistoryField(cols[6], isLegacy)
                                        , Cmd:      UnescapeHistoryField(cols[7], isLegacy) })
            } else if (cols.Length() = 6) {
                u := UnescapeHistoryField(cols[4], false)
                isLegacy := !InStr(cols[6], "__QUOT__")
                TempHistoryRecords.Push({ Time:     cols[1]
                                        , Mode:     cols[2]
                                        , Site:     ExtractSiteFallback(u)
                                        , Uploader: ""
                                        , Channel:  ""
                                        , Title:    cols[3]
                                        , Url:      u
                                        , Info:     UnescapeHistoryField(cols[5], isLegacy)
                                        , Cmd:      UnescapeHistoryField(cols[6], isLegacy) })
            } else {
                TempHistoryRecords.Push({ Time:     cols[1]
                                        , Mode:     cols[2]
                                        , Site:     ExtractSiteFallback(cols[3])
                                        , Uploader: ""
                                        , Channel:  ""
                                        , Title:    "(No Title)"
                                        , Url:      cols[3]
                                        , Info:     cols[4]
                                        , Cmd:      cols[5] })
            }
        }
    }
return

; Cancel / Esc / × ボタン：データ変更は破棄し、UI状態（ウィンドウ位置サイズ・カラム幅・並び順）は保存して閉じる
DlHistoryGuiClose:
DlHistoryGuiEscape:
    CleanupGuiTooltips("DlHistory")
    SaveHistoryUiState()
    UnregisterZebraListView(hHistLV)
    CleanupGuiButtons("DlHistory")
    Gui, 1:-Disabled
    Gui, DlHistory:Destroy
    Gui, 1:Show
return
}

; ==============================================================================
; Execution History からの拡大コマンド表示サブGUI
; ==============================================================================
ShowCmdPreviewWindowFromHistory(initText) {
    global
    IsHistExpFormatted := IsHistCmdFormatted

    HideAllCustomTooltips()
    Gui, DlHistory:+Disabled
    Gui, HistCmdExp:New, +OwnerDlHistory +Resize +MinSize500x300 +LabelHistCmdExpGui, Full Command Viewer
    Gui, HistCmdExp:Color, 414756, 272C3A
    Gui, HistCmdExp:Font, s13 cE9EEF4, Segoe UI

    Gui, HistCmdExp:Add, Edit, vV_HistCmdExp_Box hwndH_sub_gui x15 y15 w900 h450 ReadOnly -WantReturn -Wrap HScroll, %initText%

    initBtnLbl := IsHistExpFormatted ? "Single Line" : "Format"
    AddCustomBtn("BtnHExpFormat", "x15 y475 w110 h34",  "HistCmdExpFormat",   initBtnLbl, "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "HistCmdExp", "s12 w600")
    AddCustomBtn("BtnHExpCopy",   "x715 y475 w95 h34",  "HistCmdExpCopy",     "Copy",       "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "HistCmdExp", "s12 w600")
    AddCustomBtn("BtnHExpClose",  "x820 y475 w95 h34",  "HistCmdExpGuiClose", "Close",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "HistCmdExp", "s12 w600")

    showOpts := GetWindowShowOpts("CmdPreview", 930, 525)
    Gui, HistCmdExp:Show, %showOpts%
    ApplyWindowPos("HistCmdExp", "CmdPreview")
    return

HistCmdExpGuiSize:
    If (A_EventInfo = 1)
        return
    editW := A_GuiWidth - 30
    editH := A_GuiHeight - 75
    btnY  := A_GuiHeight - 48
    GuiControl, HistCmdExp:Move, V_HistCmdExp_Box, % "w" editW " h" editH
    MoveCustomBtn("BtnHExpFormat", 15, btnY)
    MoveCustomBtn("BtnHExpCopy",   A_GuiWidth - 215, btnY)
    MoveCustomBtn("BtnHExpClose",  A_GuiWidth - 110, btnY)
return

HistCmdExpFormat:
    Gui, HistCmdExp:Submit, NoHide
    singleLines := RegExReplace(V_HistCmdExp_Box, "\R+(?!(?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp\b))", " ")
    singleLines := RegExReplace(singleLines, "\R{2,}", "`r`n")
    singleLines := Trim(singleLines, " `r`n")

    If (!IsHistExpFormatted) {
        formattedAll := ""
        Loop, Parse, singleLines, `n, `r
        {
            if (Trim(A_LoopField) = "")
                continue
            formattedItem := FormatCliArgs(A_LoopField)
            formattedItem := RegExReplace(formattedItem, "^((?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp))\s+(""https?://[^""]+"")", "$1`r`n$2")
            formattedAll .= formattedItem . "`r`n`r`n"
        }
        GuiControl, HistCmdExp:, V_HistCmdExp_Box, % RTrim(formattedAll, "`r`n")
        GuiControl, HistCmdExp:, BtnHExpFormat_TXT, Single Line
        IsHistExpFormatted := true
    } Else {
        GuiControl, HistCmdExp:, V_HistCmdExp_Box, %singleLines%
        GuiControl, HistCmdExp:, BtnHExpFormat_TXT, Format
        IsHistExpFormatted := false
    }
    PostMessage, 0x00B1, 0, 0,, ahk_id %H_sub_gui%
return

HistCmdExpCopy:
    Gui, HistCmdExp:Submit, NoHide
    copyText := RegExReplace(V_HistCmdExp_Box, "\R+(?!(?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp\b))", " ")
    copyText := RegExReplace(copyText, "\R{2,}", "`r`n")
    Clipboard := Trim(copyText, " `r`n")
    ToolTip, Command copied to clipboard.
    SetTimer, RemoveHistToolTip, -1500
return

HistCmdExpGuiClose:
HistCmdExpGuiEscape:
    SaveWindowPos("HistCmdExp", "CmdPreview")
    CleanupGuiButtons("HistCmdExp")
    Gui, DlHistory:-Disabled
    Gui, HistCmdExp:Destroy
    Gui, DlHistory:Show
return
}

PopulateHistoryListView(filterText := "", modeFilter := "All") {
    global TempHistoryRecords, HistLastSortCol, HistSortDesc
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    LV_Delete()

    total := TempHistoryRecords.Length()
    shown := 0
    Loop, %total% {
        idx := total - A_Index + 1
        rec := TempHistoryRecords[idx]

        ; 1. Modeドロップダウンによる絞り込み
        if (modeFilter != "" && modeFilter != "All" && rec.Mode != modeFilter)
            continue

        ; 2. 検索テキストによる絞り込み（コマンド文字列 rec.Cmd も検索対象に含まれる）
        if (filterText != "") {
            haystack := rec.Time " " rec.Mode " " rec.Site " " rec.Uploader " " rec.Channel " " rec.Title " " rec.Url " " rec.Info " " rec.Cmd
            if !InStr(haystack, filterText)
                continue
        }

        LV_Add("", rec.Time, rec.Mode, rec.Site, rec.Uploader, rec.Channel, rec.Title, rec.Url, rec.Info, idx)
        shown++
    }

    ; カラムクリックで並び替え済みの場合は、再描画後もそのソート順とヘッダー矢印を再適用
    if (HistLastSortCol > 0) {
        sortOpt := HistSortDesc ? "SortDesc" : "Sort"
        if (HistLastSortCol = 9)
            sortOpt .= " Integer"
        LV_ModifyCol(HistLastSortCol, sortOpt)
        UpdateHistorySortHeader(HistLastSortCol, HistSortDesc)
    }

    GuiControl, DlHistory:, Lbl_HistCount, % "Showing: " shown " / " total
}

UpdateHistoryCmdPreview() {
    global TempHistoryRecords
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV

    selCmds := []
    row := 0
    Loop {
        row := LV_GetNext(row)
        if (!row)
            break
        LV_GetText(origIdx, row, 9)
        idx := origIdx + 0
        if (idx >= 1 && idx <= TempHistoryRecords.Length()) {
            c := TempHistoryRecords[idx].Cmd
            if (c != "")
                selCmds.Push(c)
        }
    }

    if (selCmds.Length() = 0) {
        GuiControl, DlHistory:, V_HistCmdPreview,
        SetCustomBtnEnable("BtnHistCmdExpand", 0)
        return
    }

    SetCustomBtnEnable("BtnHistCmdExpand", 1)
    outText := ""
    For _, c in selCmds
        outText .= c . "`r`n"
    GuiControl, DlHistory:, V_HistCmdPreview, % RTrim(outText, "`r`n")
}

UpdateHistoryActionBtns() {
    global TempHistoryRecords
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    selCount := LV_GetCount("Selected")
    hasSel := (selCount > 0)

    hasAnyValidUrl := false
    row := 0
    Loop {
        row := LV_GetNext(row)
        if (!row)
            break
        LV_GetText(origIdx, row, 9)
        idx := origIdx + 0
        selUrl := (idx >= 1 && idx <= TempHistoryRecords.Length()) ? TempHistoryRecords[idx].Url : ""
        if (selUrl != "" && selUrl != "(No URL)") {
            hasAnyValidUrl := true
            break
        }
    }

    hasValidDir := false
    if (selCount = 1) {
        firstRow := LV_GetNext(0)
        LV_GetText(origIdx, firstRow, 9)
        idx := origIdx + 0
        if (idx >= 1 && idx <= TempHistoryRecords.Length()) {
            selMode := TempHistoryRecords[idx].Mode
            selInfo := TempHistoryRecords[idx].Info
            if (selMode = "Download" && selInfo != "" && FileExist(selInfo))
                hasValidDir := true
        }
    }

    SetCustomBtnEnable("BtnHistAddUrl",   hasAnyValidUrl)
    SetCustomBtnEnable("BtnHistCopyUrl",  hasAnyValidUrl)
    SetCustomBtnEnable("BtnHistCopyCmd",  hasSel)
    SetCustomBtnEnable("BtnHistOpenDir",  hasValidDir)
    SetCustomBtnEnable("BtnHistDelRow",   hasSel)
    SetCustomBtnEnable("BtnHistClearAll", (LV_GetCount() > 0))
    UpdateHistoryCmdPreview()
}

ExtractSiteFallback(url) {
    if RegExMatch(url, "i)^https?://(?:www\.|m\.)?([^/:?#]+)", m)
        return m1
    return "-"
}

OnOpenDataFolder:
    Run, explorer.exe "%DataDir%"
return

; Textコントロールにマウスクリックを認識させるためのダミーラベル
CustomBtn_DummyClick:
return

GuiDropFiles:
    If (A_GuiControl = "V_Edit") {
        CombinedText := ""
        Loop, Parse, A_GuiEvent, `n, `r
        {
            DroppedItem := A_LoopField
            If (DroppedItem = "" || !FileExist(DroppedItem))
                continue

            FileGetAttrib, attr, %DroppedItem%
            If InStr(attr, "D") {
                ; フォルダがドロップされた場合：配下の対応ファイル（サブフォルダ含む）を一括走査
                Loop, Files, %DroppedItem%\*.*, FR
                {
                    If A_LoopFileExt in txt,url,lnk,csv,md,log
                    {
                        extracted := ReadDroppedFileContent(A_LoopFileFullPath)
                        If (extracted != "") {
                            If (CombinedText != "")
                                CombinedText .= "`r`n"
                            CombinedText .= extracted
                        }
                    }
                }
            } Else {
                ; 単一ファイルがドロップされた場合（拡張子問わずテキストとして読み取り試行）
                extracted := ReadDroppedFileContent(DroppedItem)
                If (extracted != "") {
                    If (CombinedText != "")
                        CombinedText .= "`r`n"
                    CombinedText .= extracted
                }
            }
        }
        invertMode := (GetKeyState("Ctrl", "P") && GetKeyState("Shift", "P"))
        origAppend := Opt_Append
        if (invertMode)
            Opt_Append := Opt_Append ? 0 : 1
        ApplyInputUrlsText(CombinedText, "(Dropped item is empty)", "(No valid URLs in dropped item)")
        Opt_Append := origAppend
    } Else If (A_GuiControl = "V_dl_dir" || A_GuiControl = "V_tmp_dir") {
        targetCtrl := A_GuiControl
        Loop, Parse, A_GuiEvent, `n, `r
        {
            DroppedPath := Trim(A_LoopField, " `t""")
            If (DroppedPath = "" || !FileExist(DroppedPath))
                continue

            FileGetAttrib, attr, %DroppedPath%
            If !InStr(attr, "D") {
                ; ファイルがドロップされた場合はその親フォルダを取得
                SplitPath, DroppedPath, , DroppedPath
            }
            If (DroppedPath != "") {
                ; Temp Path へドロップされた際に「Same as Download Path」がONなら自動解除
                If (targetCtrl = "V_tmp_dir") {
                    GuiControlGet, isSamePath, 1:, V_same_dl_path
                    If (isSamePath) {
                        GuiControl, 1:, V_same_dl_path, 0
                        Gosub, ToggleTempPath
                    }
                }
                AddComboHistory(targetCtrl, DroppedPath)
                break
            }
        }
    }
return

; ==============================================================================
; ドロップされたファイル（.txt / .url / .lnk 等）からテキスト/URLを抽出する関数
; ==============================================================================
ReadDroppedFileContent(filePath) {
    SplitPath, filePath, , , ext

    ; 1. Windowsショートカット (.lnk) の場合：ターゲットや引数からURLを抽出
    if (ext = "lnk") {
        FileGetShortcut, %filePath%, outTarget, , outArgs
        combined := outTarget " " outArgs
        if RegExMatch(combined, "i)https?://[^\s""'<>]+", m)
            return m
        return ""
    }

    ; 2. インターネットショートカット (.url) の場合：INI形式の URL= 行を優先抽出
    if (ext = "url") {
        IniRead, shortcutUrl, %filePath%, InternetShortcut, URL, ERROR
        if (shortcutUrl != "ERROR" && Trim(shortcutUrl) != "")
            return Trim(shortcutUrl)
    }

    ; 3. 通常のテキストファイル（UTF-8 / Shift-JIS 自動フォールバック）
    FileRead, content, *P65001 %filePath%
    ; UTF-8で文字化け（置換文字 U+FFFD）が含まれる場合はシステム既定コードページで再読込
    if InStr(content, Chr(0xFFFD)) {
        FileRead, content, %filePath%
    }
    return content
}

DirSelect:
Gui, 1:+OwnDialogs
Gui,Submit,NoHide
If GetKeyState("Ctrl", "P") {
	openDir := RTrim(V_dl_dir, "\")
	If (SubStr(openDir, 0) = ":")
		openDir .= "\"
	If FileExist(openDir)
		Run, explorer.exe "%openDir%"
	Else
		MsgBox, 48, Folder Not Found, The Download Path folder does not exist yet:`n%openDir%
	return
}
FileSelectFolder,o,*%V_dl_dir%,,Select Download Folder
If(ErrorLevel=0)
	AddComboHistory("V_dl_dir",o)
return

TmpDirSelect:
Gui, 1:+OwnDialogs
Gui,Submit,NoHide
If GetKeyState("Ctrl", "P") {
	targetTmp := V_same_dl_path ? V_dl_dir : V_tmp_dir
	openDir := RTrim(targetTmp, "\")
	If (SubStr(openDir, 0) = ":")
		openDir .= "\"
	If FileExist(openDir)
		Run, explorer.exe "%openDir%"
	Else
		MsgBox, 48, Folder Not Found, The Temp Path folder does not exist yet:`n%openDir%
	return
}
FileSelectFolder,o,*%V_tmp_dir%,,Select Temp Folder
If(ErrorLevel=0)
	AddComboHistory("V_tmp_dir",o)
return

ToggleTempPath:
Gui,Submit,NoHide
If(V_same_dl_path){ ; チェックON：入力欄を無効化し、Download Pathと同じ文字を表示
	GuiControl,Disable,V_tmp_dir
	SetCustomBtnEnable("BtnTmpDirSelect", 0)
	V_tmp_dir:=V_dl_dir
} else{ ; チェックOFF：入力欄を有効化
	GuiControl,Enable,V_tmp_dir
	SetCustomBtnEnable("BtnTmpDirSelect", 1)
	}
UpdateAllComboClearBtns()
Return

ToggleReferer:
Gui,Submit,NoHide
If(V_same_video_url) ; チェックON：入力欄を無効化
	GuiControl,Disable,V_referer
 else ; チェックOFF：入力欄を有効化
	GuiControl,Enable,V_referer
UpdateAllComboClearBtns()
Return

OnEditAria2:
    ShowAria2ExcludeWindow()
return

Check_aria2c:
Gui, Submit, NoHide
If (V_aria2c = "Auto") {
    GuiControl, Enable, V_aria2c_split
    SetCustomBtnEnable("BtnEditAria2", 1)
} else If (V_aria2c = "Always") {
    GuiControl, Enable, V_aria2c_split
    SetCustomBtnEnable("BtnEditAria2", 0)
} else If (V_aria2c = "Off") {
    GuiControl, Disable, V_aria2c_split
    SetCustomBtnEnable("BtnEditAria2", 0)
}
UpdateAllComboClearBtns()
return

Check_filename_template:
Gui, Submit, NoHide
If (V_filename_template = "Custom (By Site)") {
	SetCustomBtnEnable("BtnEditRules", 1)
} else {
	SetCustomBtnEnable("BtnEditRules", 0)
}
Gosub, CheckURLs ; 
return


OnOpenToolPaths:
    ShowToolPathsWindow()
return

OnCheck:
Gui, 1:+OwnDialogs
Gui, Submit, NoHide
If (V_tool_version = "GUI") {
;	FileGetTime, o, %A_ScriptFullPath%, M
;	FormatTime, o, %o%, yyyy-MM-dd HH:mm
	ShowVersionWindow("gui_ver", "GAWA Downloader Version Information", A_ScriptDir . "\resources\Main.ico", "", "","v0.0.4")
} else If (V_tool_version = "yt-dlp") {
	exe := ResolveToolPath("yt-dlp.exe", Path_ytdlp)
	if (exe = "") {
		MsgBox, 48, Not Found, yt-dlp.exe was not found.
		return
	}
	ShowVersionWindow("ytdlp_ver", "yt-dlp Version Information", exe, exe, "--version")
} else If (V_tool_version = "FFmpeg") {
	exe := ResolveToolPath("ffmpeg.exe", Path_ffmpeg)
	if (exe = "") {
		MsgBox, 48, Not Found, ffmpeg.exe was not found.
		return
	}
	ShowVersionWindow("ffmpeg_ver", "FFmpeg Version Information", exe, exe, "-version")
} else If (V_tool_version = "aria2c") {
	exe := ResolveToolPath("aria2c.exe", Path_aria2c)
	if (exe = "") {
		MsgBox, 48, Not Found, aria2c.exe was not found.
		return
	}
	ShowVersionWindow("aria2c_ver", "aria2c Version Information", exe, exe, "-v")
} else If (V_tool_version = "Deno") {
	exe := ResolveToolPath("deno.exe", Path_deno)
	if (exe = "") {
		MsgBox, 48, Not Found, deno.exe was not found.
		return
	}
	ShowVersionWindow("deno_ver", "Deno Version Information", exe, exe, "--version")
}
return

RegisterCheckboxTooltips:
    RegisterCustomTooltip(hChkClearAffix, "Auto-Clear Both"
        , "Clears both Prefix and Suffix fields automatically`nafter starting a download.", 315, 97, "TopLeft")

    RegisterCustomTooltip(hChkSameDlPath, "Same as Download Path"
        , "Uses the same folder as Download Path for`ntemporary files (-P temp:).", 295, 97, "TopRight")

    RegisterCustomTooltip(hChkSameVideoUrl, "Same as Video URL"
        , "Sets each video's own URL as the HTTP`nReferer header (--referer).", 270, 97, "TopRight")

    RegisterCustomTooltip(hChkAutoRetry, "Auto Retry"
        , "Automatically retries up to 10,000 times on network`nor fragment errors (-R 10000 --fragment-retries 10000).", 366, 97, "TopRight")

    RegisterCustomTooltip(hChkNoPlaylist, "Single Video (No Playlist)"
        , "Downloads only the single video if the URL contains`nboth a video and a playlist (--no-playlist).", 340, 97, "TopRight")

    RegisterCustomTooltip(hChkFirstVideoOnly, "First Video Only"
        , "Downloads only the first item when a playlist or`nchannel URL is provided (--playlist-end 1).", 320, 97, "TopRight")

    RegisterCustomTooltip(hChkKeepTimestamp, "Keep Timestamp"
        , "Sets the file modification time to match the server's`nLast-Modified header (--mtime).", 338, 97, "TopRight")

    RegisterCustomTooltip(hChkEmbedChapters, "Embed Chapters"
        , "Embeds chapter markers into the downloaded media file`n(--embed-chapters).", 370, 97, "TopRight")

    RegisterCustomTooltip(hChkEmbedThumbnail, "Embed Thumbnail"
        , "Embeds the thumbnail image as cover art into the file`n(--embed-thumbnail).", 352, 97, "TopRight")

    RegisterCustomTooltip(hChkExtractAudioBox, "Auto-Extract Audio (-x)"
        , "Automatically appends -x --audio-quality 0 when Format (-f)`nspecifies an audio-only stream (e.g., ba, bestaudio, 140).", 383, 97, "TopRight")

    RegisterCustomTooltip(hChkSequential, "Sequential (1 Window)"
        , "Processes multiple URLs one by one in a single console`nwindow instead of opening separate windows simultaneously.", 395, 97, "TopLeft")
    winBehaviorHelpItems := [ {label: "Auto Close", desc: "Closes the console window automatically when finished."}
                            , {label: "Keep Open on Error", desc: "Keeps the console window open only if an error occurs."}
                            , {label: "Always Keep Open", desc: "Always keeps the console window open after completion."} ]
    RegisterCustomTooltip(hWindowBehavior, "Window Behavior", winBehaviorHelpItems, 445, 155, "TopLeft")
    aria2HelpItems := [ {label: "Off", desc: "Never add aria2c parameters."}
                      , {label: "Auto", desc: "Add aria2c parameters, except for excluded sites (gear icon)."}
                      , {label: "Always", desc: "Always add aria2c parameters to all URLs."} ]
    RegisterCustomTooltip(hAria2Mode, "aria2c Mode", aria2HelpItems, 445, 130, "TopLeft")

    cookiesHelpItems := [ {label: "Browser", desc: "Extracts cookies directly from the selected browser (--cookies-from-browser)."}
                        , {label: "cookies.txt", desc: "Uses cookies.txt placed in the GAWA.exe folder (--cookies)."} ]
    RegisterCustomTooltip(hCookies, "Cookies", cookiesHelpItems, 400, 130, "TopRight")
return

; タイマー発火時にホバー継続中か確認して表示するサブルーチン
OnShowDelayedTooltip:
    if (!PendingTipHwnd)
        return
    ; クリック中や親ウィンドウ無効化直後は表示しない
    if (GetKeyState("LButton", "P") || GetKeyState("RButton", "P")) {
        PendingTipHwnd := 0
        return
    }
    MouseGetPos,,,, ctrlUnderMouse, 2
    if (ctrlUnderMouse = PendingTipHwnd) {
        ShowCustomTooltip(PendingTipHwnd)
        if (DllCall("IsWindowVisible", "Ptr", GetTipGuiHwnd(PendingTipHwnd)))
            ActiveTipHwnd := PendingTipHwnd
    }
    PendingTipHwnd := 0
return

GetTipGuiHwnd(targetHwnd) {
    global CustomTooltips
    tip := CustomTooltips[targetHwnd]
    if (!IsObject(tip))
        return 0
    Gui, % tip.GuiName ":+LastFoundExist"
    return WinExist()
}

GuiClose:
SaveWindowPos("1", (ViewMode = "Mini") ? "Main_Mini" : "Main")
Gosub, SaveSiteRulesToIni
Gosub, SaveAria2ExcludeToIni
Gosub, SaveSortOrderToIni
Gosub, SaveUserSortPresetsToIni ; 
Gosub, SaveTextPresetsToIni ; 
Gosub, SaveSettings

; HBITMAP とブラシ、GDI+ の解放
if (IsObject(ComboClearMap)) {
    For key, info in ComboClearMap {
        if (IsObject(info) && info.ctrlVar = key) {
            DllCall("DeleteObject", "Ptr", info.hBmpNormal)
            DllCall("DeleteObject", "Ptr", info.hBmpHover)
            DllCall("DeleteObject", "Ptr", info.hBmpPress)
        }
    }
}
if (hBrushDisabled)
    DllCall("DeleteObject", "Ptr", hBrushDisabled)
if (hBrushReadOnly)
    DllCall("DeleteObject", "Ptr", hBrushReadOnly)
 if (GdipToken)
     DllCall("gdiplus\GdiplusShutdown", "Ptr", GdipToken)
Loop, Files, %A_Temp%\gawa_*.bat
{
    age := A_Now
    EnvSub, age, %A_LoopFileTimeModified%, Hours
    if (age >= 24)
        FileDelete, %A_LoopFileFullPath%
}
 ExitApp

;;関数群ーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーーー;;

; ==============================================================================
; URL抽出用の共通正規表現パターンを返すヘルパー関数
; （IDN日本語ドメイン対応・日本語パス対応・全角句読点/括弧の巻き込み防止）
; ==============================================================================
Fu_GetUrlRegex() {
    ; ドメイン部分: 英数字・ハイフン・非ASCII文字(日本語ドメイン等) + TLD、または localhost / IPv4
    ; パス部分: 半角URL許可文字 ＋ 全角スペース・全角句読点・全角括弧などを除いた非ASCII文字を許可
    nonAsciiPath := "\x{0080}-\x{2FFF}\x{3003}-\x{3007}\x{3012}-\x{3013}\x{3016}-\x{FF07}\x{FF0A}-\x{FF1B}\x{FF1F}-\x{FF3A}\x{FF3C}\x{FF3E}-\x{FF5A}\x{FF5C}\x{FF5E}-\x{FFFF}"
    return "i)https?://(?:(?:[a-z0-9\x{0080}-\x{FFFF}-]+\.)+[a-z\x{0080}-\x{FFFF}]{2,}|localhost|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?(?:[/?#][a-zA-Z0-9\-._~:/?#\[\]@!$&'()*+,;=%" . nonAsciiPath . "]*)?"
}

; ==============================================================================
; 抽出されたURLの末尾記号・括弧バランスを整える共通ヘルパー関数
; ==============================================================================
Fu_CleanMatchedUrl(url) {
    ; 1. 末尾の句読点・引用符・全角/半角の閉じ括弧・セミコロン・カンマを除去
    ;    ※ 半角丸括弧 ")" は次のステップでペア判定するためここでは除外
    url := RegExReplace(url, "[""'\]\}>」』】〕〉》）＞、。,．;；！!？?]+$")

    ; 2. 対になる半角丸括弧 () のバランス調整（Wikipedia等のURL内括弧を保護しつつ、外側の余分な閉じ括弧を除去）
    loop {
        if (SubStr(url, 0) = ")") {
            StrReplace(url, "(", "(", openCnt)
            StrReplace(url, ")", ")", closeCnt)
            if (closeCnt > openCnt) {
                url := SubStr(url, 1, StrLen(url) - 1)
                continue
            }
        }
        break
    }

    ; 3. 括弧を削ったあとに露出した末尾の引用符・句読点があれば再度除去
    return RegExReplace(url, "[""'\]\}>」』】〕〉》）＞、。,．;；！!？?]+$")
}

; ==============================================================================
; 編集欄から有効なURLのみを抽出する関数
; ==============================================================================
Fu_extract_URL() {
    GuiControlGet, outV_Edit,, V_Edit
    pos := 1
    result := ""
    urlRegex := Fu_GetUrlRegex()
    while (pos := RegExMatch(outV_Edit, urlRegex, m, pos)) {
        cleanUrl := Fu_CleanMatchedUrl(m)
        result .= cleanUrl "`n"
        pos += StrLen(m)
    }
    return RTrim(result, "`r`n")
}

; ==============================================================================
; 貼り付け・ドロップ時のURL抽出・補完・正規化・重複除去関数（修正版）
; ==============================================================================
Fu_ProcessURLs(inputText, doParse := 1, doDedupe := 1) {
    Result := ""
    validUrlRegex := Fu_GetUrlRegex()
    validUrlBody  := SubStr(validUrlRegex, 3) ; 先頭の "i)" を除いた本体
    nonAsciiPath  := "\x{0080}-\x{2FFF}\x{3003}-\x{3007}\x{3012}-\x{3013}\x{3016}-\x{FF07}\x{FF0A}-\x{FF1B}\x{FF1F}-\x{FF3A}\x{FF3C}\x{FF3E}-\x{FF5A}\x{FF5C}\x{FF5E}-\x{FFFF}"

    Loop, Parse, inputText, `n, `r
    {
        Line := Trim(A_LoopField, " `t　")
        if (Line = "")
            continue

        if (doParse) {
            ; 1. 欠落した h の補完（ttp:// -> http://, ttps:// -> https://）
            Line := RegExReplace(Line, "i)(^|[\s""'<>「『（(【\[,;])(ttps?://)", "$1h$2")

            ; 2. フルURLをすべて抽出（抽出済み部分は元の match 長でスペース置換）
            Pos := 1
            while (Pos := RegExMatch(Line, validUrlRegex, match, Pos)) {
                cleanMatch := Fu_CleanMatchedUrl(match)
                Result .= cleanMatch . "`n"
                mask := Format("{:" StrLen(match) "}", "")
                Line := SubStr(Line, 1, Pos - 1) . mask . SubStr(Line, Pos + StrLen(match))
                Pos += StrLen(match)
            }

            ; 3. 残った文字列からプロトコルなしドメインを抽出
            ; ★修正：日本語文章+スラッシュの誤爆を防ぐため、プロトコルなし補完のドメイン部はASCII英数字・ハイフンに限定
            domPos := 1
            domRegex := "i)(?:^|[\s""'<>「『（(【\[,;])((?:(?:[a-z0-9-]+\.)+[a-z]{2,10}|localhost|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?/[a-zA-Z0-9\-._~:/?#\[\]@!$&'()*+,;=%" . nonAsciiPath . "]+)"
            while (domPos := RegExMatch(Line, domRegex, m, domPos)) {
                ; ファイル名・バージョン表記・拡張子ライクな文字列の誤爆を除外
                if !RegExMatch(m1, "i)^(?:v?\d+(?:\.\d+)+|[^/]+\.(?:txt|url|lnk|csv|md|log|ini|conf|json|xml|yaml|yml|toml|bak\d*|tmp|zip|rar|7z|tar|gz|mp4|mkv|webm|avi|mov|mp3|m4a|flac|wav|ogg|jpg|jpeg|png|gif|webp|pdf|exe|dll|bat|ps1|ahk|py|js|jsp|asp|aspx|net|html|htm|php))(?:/|$)") {
                    cleanDom := Fu_CleanMatchedUrl(m1)
                    Result .= "https://" . cleanDom . "`n"
                    mask := Format("{:" StrLen(m) "}", "")
                    Line := SubStr(Line, 1, domPos - 1) . mask . SubStr(Line, domPos + StrLen(m))
                }
                domPos += StrLen(m)
            }

            ; 4. ニコニコ動画の単体ID（sm12345 / nm12345 / so12345）補完
            if RegExMatch(Trim(Line), "i)^(?:sm|nm|so)\d{1,10}$", nicoMatch) {
                StringLower, nicoId, nicoMatch
                Result .= "https://www.nicovideo.jp/watch/" . nicoId . "`n"
            }

            ; 5. 孤立した YouTube の断片（watch?v=... / v=...）を復元
            ytPos := 1
            while (ytPos := RegExMatch(Line, "i)(?:^|[\s""'<>「『（(【\[,;])((?:watch\?)?v=[a-zA-Z0-9_-]{11}(?:[&#][a-zA-Z0-9\-._~:/?#\[\]@!$&'()*+,;=%]*)?)", ytMatch, ytPos)) {
                frag := Fu_CleanMatchedUrl(ytMatch1)
                if RegExMatch(frag, "i)^(?:watch\?)?v=([a-zA-Z0-9_-]{11})(.*)$", vm)
                    Result .= "https://www.youtube.com/watch?v=" . vm1 . vm2 . "`n"
                ytPos += StrLen(ytMatch)
            }
        } else {
            Result .= Line . "`n"
        }
    }

    CheckList := {}
    fix := ""
    Loop, Parse, Result, `n, `r
    {
        CurrentLine := A_LoopField
        if (CurrentLine = "")
            continue

        if (doParse) {
            ; 1. Googleリダイレクト解除
            ; ★修正：/imgres の場合は imgrefurl を最優先で抽出し、元URLの #フラグメント も保持する
            Loop, 2 {
                if RegExMatch(CurrentLine, "i)^https?://(?:[^/]+\.)?google\.[a-z.]+/(url|imgres)\b([^#]*)(#.*)?$", gMatch) {
                    gPath  := gMatch1
                    gQuery := gMatch2
                    gFrag  := gMatch3
                    extractedTarget := ""

                    if (gPath = "imgres" && RegExMatch(gQuery, "i)[?&]imgrefurl=(https?(?:%3A|:)[^&$#]+)", pm))
                        extractedTarget := pm1
                    else if RegExMatch(gQuery, "i)[?&](?:url|q)=(https?(?:%3A|:)[^&$#]+)", pm)
                        extractedTarget := pm1

                    if (extractedTarget != "") {
                        decoded := Fu_UriDecodeUTF8(extractedTarget, false)
                        decoded := RegExReplace(decoded, "[\r\n]+", "")
                        decoded := Fu_CleanMatchedUrl(StrReplace(decoded, " ", "%20"))
                        ; デコード先にフラグメントが無く、元のリダイレクトURLにフラグメントがあれば引き継ぐ
                        if (gFrag != "" && !InStr(decoded, "#"))
                            decoded .= gFrag
                        CurrentLine := decoded
                        continue
                    }
                }
                break
            }

            ; 2. YouTubeの正規化
            ;watch の直後を (?=[?#]) で厳密化し、youtu.be/ID/extra のような追加パスがある場合は誤改変しない
            if RegExMatch(CurrentLine, "i)^https?://(?:www\.|m\.|music\.)?(youtu\.be/|youtube\.com/(?:(embed/|shorts/|v/|live/)|watch(?=[?#])))([^\s&#?/]+)(.*)$", m) {
                fragPart := ""
                workUrl  := CurrentLine
                hashPos  := InStr(workUrl, "#")
                if (hashPos > 0) {
                    fragPart := SubStr(workUrl, hashPos)
                    workUrl  := SubStr(workUrl, 1, hashPos - 1)
                }

                vid      := ""
                rest     := ""
                basePath := "https://www.youtube.com/watch?v="

                if RegExMatch(workUrl, "i)^https?://(?:www\.|m\.|music\.)?youtube\.com/watch\?") {
                    if RegExMatch(workUrl, "[?&]v=([a-zA-Z0-9_-]{11})", vm) {
                        vid  := vm1
                        rest := RegExReplace(workUrl, "^https?://[^?]+\?", "")
                        rest := StrReplace(rest, "?", "&")
                        rest := RegExReplace(rest, "i)(^|&)(?:v|si|pp|feature)=[^&]*", "")
                    }
                } else if ((m1 = "youtu.be/" || m2 != "") && RegExMatch(m3, "^([a-zA-Z0-9_-]{11})$") && (m4 = "" || SubStr(m4, 1, 1) = "?" || SubStr(m4, 1, 1) = "#")) {
                    vid := m3
                    if (m2 = "shorts/" || m2 = "live/") {
                        StringLower, subDir, m2
                        basePath := "https://www.youtube.com/" . subDir
                    }
                    qPos := InStr(workUrl, "?")
                    if (qPos > 0) {
                        rest := SubStr(workUrl, qPos + 1)
                        rest := StrReplace(rest, "?", "&")
                        rest := RegExReplace(rest, "i)(^|&)(?:si|pp|feature)=[^&]*", "")
                    }
                }

                rest := RegExReplace(rest, "&{2,}", "&")
                rest := Trim(rest, "&")

                if (vid != "") {
                    if (basePath = "https://www.youtube.com/watch?v=")
                        CurrentLine := basePath . vid . (rest != "" ? "&" . rest : "") . fragPart
                    else
                        CurrentLine := basePath . vid . (rest != "" ? "?" . rest : "") . fragPart
                }
            }
            ; 3. X (Twitter) の正規化
            else if RegExMatch(CurrentLine, "i)^https?://(?:www\.|mobile\.)?(?:x|twitter)\.com/([^/?#]+/status/\d+)", m) {
                CurrentLine := "https://x.com/" . m1
            }
            ; 4. 最終チェック
            else if !RegExMatch(CurrentLine, "i)^" . validUrlBody . "$") {
                continue
            }
        }

        if (doDedupe) {
            if (!CheckList.HasKey(CurrentLine)) {
                fix .= CurrentLine . "`r`n"
                CheckList[CurrentLine] := 1
            }
        } else {
            fix .= CurrentLine . "`r`n"
        }
    }
    return RTrim(fix, "`r`n")
}

; ==============================================================================
; UTF-8対応 URLデコード関数（デコード後に制御文字を除去する安全版）
; ==============================================================================
Fu_UriDecodeUTF8(str, plusAsSpace := false) {
    if (plusAsSpace)
        str := StrReplace(str, "+", " ")

    out := ""
    pos := 1
    while (foundPos := RegExMatch(str, "(?:%[0-9A-Fa-f]{2})+", hexBlock, pos)) {
        out .= SubStr(str, pos, foundPos - pos)

        byteCount := StrLen(hexBlock) // 3
        VarSetCapacity(buf, byteCount + 2, 0)
        Loop, %byteCount% {
            hex := SubStr(hexBlock, (A_Index - 1) * 3 + 2, 2)
            NumPut("0x" . hex, buf, A_Index - 1, "UChar")
        }
        decodedChunk := StrGet(&buf, byteCount, "UTF-8")
        ; ★修正：UTF-8文字列として復元した後に制御文字（改行・NUL・DEL等）を除去
        decodedChunk := RegExReplace(decodedChunk, "[\x00-\x1F\x7F]+", "")
        out .= decodedChunk

        pos := foundPos + StrLen(hexBlock)
    }
    out .= SubStr(str, pos)
    return out
}

Fu_choice_parameters(){
global
Gui,Submit,NoHide

;RESOLUTION
If(V_res="")
	res:=""
else If(V_res="Max")
	res:=",res"
else If(V_res="8K")
	res:=",res:4320"
else If(V_res="4K")
	res:=",res:2160"
else If(V_res="Min")
	res:=",+res"
else If RegExMatch(V_res, "^~(\d+)p$", m)
	res:=",res~" m1
else If RegExMatch(V_res, "^(\d+)p$", m)
	res:=",res:" m1

;A-Lang
If(V_alang="No Orig")
	lang:=",-lang:orig"
else If RegExMatch(Trim(V_alang), "^([a-zA-Z0-9-]+)", m) {
	StringLower,alang_lower,m1
	lang:=",lang:" alang_lower
} else
	lang:=""

;FPS
If(V_fps="")
	fps:=""
else If(V_fps="Max")
	fps:=",fps"
else If(V_fps="Min")
	fps:=",+fps"
else If RegExMatch(V_fps, "^~(\d+)fps$", m)
	fps:=",fps~" m1
else If RegExMatch(V_fps, "^(\d+)fps$", m)
	fps:=",fps:" m1

;VBR
If(V_vbr="")
	vbr:=""
else If(V_vbr="Max")
	vbr:=",vbr"
else If(SubStr(V_vbr, 1, 1) = "~")
	vbr:=",vbr" V_vbr
else If(V_vbr="Min")
	vbr:=",+vbr"

;ABR
If(V_abr="")
	abr:=""
else If(V_abr="Max")
	abr:=",abr"
else If(SubStr(V_abr, 1, 1) = "~")
	abr:=",abr" V_abr
else If(V_abr="Min")
	abr:=",+abr"

;Size
If(V_size="")
	size:=""
else If(V_size="Max")
	size:=",size"
else If(SubStr(V_size, 1, 1) = "~")
	size:=",size" V_size
else If(V_size="Min")
	size:=",+size"

;V-Ext
If(V_vext="")
	vext:=""
else If(V_vext="MP4")
	vext:=",vext:mp4"
else If(V_vext="WebM")
	vext:=",vext:webm"
else If(V_vext="MKV")
	vext:=",vext:mkv"
else If(V_vext="MOV")
	vext:=",vext:mov"
else If(V_vext="FLV")
	vext:=",vext:flv"
else If(V_vext="AVI")
	vext:=",vext:avi"
else If(V_vext="3GP")
	vext:=",vext:3gp"

;A-Ext
If(V_aext="")
	aext:=""
else If(V_aext="M4A")
	aext:=",aext:m4a"
else If(V_aext="WebM")
	aext:=",aext:webm"
else If(V_aext="Opus")
	aext:=",aext:opus"
else If(V_aext="MP3")
	aext:=",aext:mp3"
else If(V_aext="FLAC")
	aext:=",aext:flac"
else If(V_aext="OGG")
	aext:=",aext:ogg"
else If(V_aext="WAV")
	aext:=",aext:wav"
else If(V_aext="AAC")
	aext:=",aext:aac"

;HDR
If(V_hdr="")
	hdr:=""
else If(V_hdr="Max")
	hdr:=",hdr"
else If(V_hdr="No HDR")
	hdr:=",-hdr"
else If(V_hdr="DV")
	hdr:=",hdr:dv"
else If(V_hdr="HDR12")
	hdr:=",hdr:12"
else If(V_hdr="HDR10+")
	hdr:=",hdr:10+"
else If(V_hdr="HDR10")
	hdr:=",hdr:10"
else If(V_hdr="HLG")
	hdr:=",hdr:hlg"
else If(V_hdr="SDR")
	hdr:=",sdr"
else If(V_hdr="Min")
	hdr:=",+hdr"

;VCODEC
If(V_vcodec="")
	vcodec:=""
else If(V_vcodec="AV1")
	vcodec:=",vcodec:av01"
else If(V_vcodec="No AV1")
	vcodec:=",-vcodec:av01"
else If(V_vcodec="VP9.2")
	vcodec:=",vcodec:vp9.2"
else If(V_vcodec="VP9")
	vcodec:=",vcodec:vp9"
else If(V_vcodec="HEVC")
	vcodec:=",vcodec:hevc"
else If(V_vcodec="H.264")
	vcodec:=",vcodec:h264"
else If(V_vcodec="VP8")
	vcodec:=",vcodec:vp8"
else If(V_vcodec="ProRes")
	vcodec:=",vcodec:prores"
else If(V_vcodec="Theora")
	vcodec:=",vcodec:theora"
else If(V_vcodec="MPEG-4")
	vcodec:=",vcodec:mp4v"

;ACODEC
If(V_acodec="")
	acodec:=""
else If(V_acodec="Opus")
	acodec:=",acodec:opus"
else If(V_acodec="AAC")
	acodec:=",acodec:aac"
else If(V_acodec="FLAC")
	acodec:=",acodec:flac"
else If(V_acodec="ALAC")
	acodec:=",acodec:alac"
else If(V_acodec="Vorbis")
	acodec:=",acodec:vorbis"
else If(V_acodec="MP3")
	acodec:=",acodec:mp3"
else If(V_acodec="AC3")
	acodec:=",acodec:ac3"
else If(V_acodec="EAC3")
	acodec:=",acodec:eac3"
else If(V_acodec="DTS")
	acodec:=",acodec:dts"
else If(V_acodec="WAV")
	acodec:=",acodec:pcm"

;Protocol
If(V_proto="")
	proto:=""
else If(V_proto="No M3U8")
	proto:=",-proto:m3u8"
else If(V_proto="DASH")
	proto:=",proto:http_dash_segments"
else {
	StringLower, proto_lower, V_proto
	proto:=",proto:" proto_lower
	}


sortMap := { lang: lang, res: res, fps: fps, hdr: hdr
           , vcodec: vcodec, vbr: vbr, acodec: acodec, abr: abr
           , size: size, proto: proto, vext: vext, aext: aext }

sortStr := ""
For _, item in SortOrderList {
	val := sortMap[item.Key]
	if (val != "")
		sortStr .= val
}

If (sortStr != "") {
	sort := "-S " . x . LTrim(sortStr, ",") . x
} else {
	sort := ""
}

; 1. Extra Options の取得
If RegExMatch(V_extra_options,"[^\s　]")
    additional := Fu_NormalizeCliChars(V_extra_options)
else
    additional := ""

; 2. 音声抽出（-x / --extract-audio）の判定
isAudioExtract:=0

; (A) Extra Options にすでに -x または --extract-audio が手入力されているかチェック（先頭・中間・末尾すべて対応）
If RegExMatch(additional,"(^|\s)(-x|--extract-audio)(\s|$)"){
	isAudioExtract:=1
}

; (B) -f の指定内容とチェックボックス（V_extract_audio_only）による自動判定
If RegExMatch(V_format,"[^\s　]"){ ;-f に空白やタブ以外が1文字以上有れば
	format:="-f" " " x Trim(V_format) x
	If (V_extract_audio_only = 1 && Fu_IsAudioOnlyFormat(V_format)) {
		isAudioExtract:=1
	}
} else {
	format:=""
}

; 3. 音声抽出時のオプション組み立て（Extra Options 側に記述がなければ追加）
extractParam := ""
If (isAudioExtract) {
	if !RegExMatch(additional, "(^|\s)(-x|--extract-audio)(\s|$)")
		extractParam .= " -x"
	; 音質指定が未入力なら最高音質(--audio-quality 0)を自動付与
	if !RegExMatch(additional, "(^|\s)--audio-quality(\s|$)")
		extractParam .= " --audio-quality 0"
	extractParam := Trim(extractParam)
}

; 4. パラメーター結合＆連続スペース整理
parameters := sort " " format " " extractParam " " additional
parameters := RegExReplace(parameters, "\s{2,}", " ")
parameters := Trim(parameters)
}

Fu_options(){
global
Gui,Submit,NoHide

If(V_same_dl_path) ; チェックON：TEMP Pathを表示は変更せずにDownload Pathと内部的に同じにする
	V_tmp_dir:=V_dl_dir

If(no_dir_check!=1){
	DirRegex:="^(?:[A-Za-z]:\\|\\\\[^\\/:*?""<>|\r\n]+\\[^\\/:*?""<>|\r\n]+\\?)(?:[^\\/:*?""<>|\r\n]+\\)*[^\\/:*?""<>|\r\n]*$"
	If !RegExMatch(V_dl_dir,DirRegex){
		Gui, 1:+OwnDialogs
		MsgBox,1,Error,The Download Path is invalid.
		exit
	}else If !RegExMatch(V_tmp_dir, DirRegex){
		Gui, 1:+OwnDialogs
		MsgBox,1,Error,The Temp Path is invalid.
		exit
		}
	}

; 末尾の \ を一旦すべて整理してから、もし末尾が「:」（つまり C: などのドライブ直下）なら \\ を補完する
V_tmp_dir := RTrim(V_tmp_dir, "\")
If(SubStr(V_tmp_dir, 0) = ":")
	V_tmp_dir .= "\\"
V_dl_dir := RTrim(V_dl_dir, "\")
If(SubStr(V_dl_dir, 0) = ":")
	V_dl_dir .= "\\"
prm_dir:="-P temp:" x V_tmp_dir x " -P home:" x V_dl_dir x

no_dir_check:=""
prefix:=""
suffix:=""
prefix := Fu_SanitizeFilenamePart(V_prefix)
suffix := Fu_SanitizeFilenamePart(V_suffix)

;FFmpeg と Deno のパス解決
ffmpegExe := ResolveToolPath("ffmpeg.exe", Path_ffmpeg)
prm_ffmpeg := (ffmpegExe != "") ? "--ffmpeg-location " x ffmpegExe x : ""

;Disable_deno が 1 のときはパス解決・引数付与を行わない
If (Disable_deno) {
	prm_deno := ""
} else {
	denoExe := ResolveToolPath("deno.exe", Path_deno)
	prm_deno := (denoExe != "") ? "--js-runtimes " x "deno:" denoExe x : ""
}

;cookie設定
If (V_cookies = "" || SkipCookiesOnce) {
	prm_cookies := ""
} else If (V_cookies = "cookies.txt") {
	cookiePath := ResolveCookiesPath()
	prm_cookies := (cookiePath != "") ? "--cookies " x cookiePath x : ""
} else {
	StringLower, cookies_lower, V_cookies
	prm_cookies := "--cookies-from-browser " cookies_lower
}
SkipCookiesOnce := false ; 1回の実行ごとにリセット
;fragments設定
If RegExMatch(V_fragments,"\d+",m)
	fragments:="-N " m
else
	fragments:=""
;Last-Modifiedヘッダをファイルの更新日時に使う設定
If(V_keep_timestamp=1)
	mtime:="--mtime"
else
	mtime:=""
;チャプターの埋め込み設定
If(V_embed_chapters=1)
	chapters:="--embed-chapters"
else
	chapters:=""
;サムネイルの埋め込み設定
If(V_embed_thumbnail=1)
	thumbnail:="--embed-thumbnail"
else
	thumbnail:=""
;オプション --playlist-end 1
If(V_first_video_only=1)
	playlist_end:="--playlist-end 1"
else
	playlist_end:=""
;Noプレイリスト設定
If(V_no_playlist=1)
	no_playlist:="--no-playlist"
else
	no_playlist:=""

;many retry設定
If(V_auto_retry=1)
	manyretry:="-R 10000 --fragment-retries 10000"
else
	manyretry:=""

o:=RegExReplace(manyretry " " fragments " " prm_cookies " " mtime " " chapters " " thumbnail " " no_playlist " " playlist_end " " prm_ffmpeg " " prm_deno," +(-{1,2}[a-zA-Z0-9])"," $1") 
o:=Trim(o) ;両端のスペースを削除
prm_options:=o " " prm_dir
prm_options_print:=Trim(RegExReplace(prm_cookies " " no_playlist " " playlist_end " " prm_deno, "\s{2,}", " ")) ;Print用
}

Fu_options_per_URL(){
global
Gui,Submit,NoHide
;リファラ設定
If(V_same_video_url) ;チェックがONなら
	referer:="--referer " x A_LoopField x
else If(RegExMatch(V_referer,"^[\s　]*$")||!RegExMatch(V_referer,"https?://.")) ;空かスペースやタブだけなら || https://. が存在しなければ
	referer:=""
else ;その他 (リファラがセットされていれば)
	referer:="--referer " x V_referer x

;ファイルネーム設定
titleExpr := (V_title_limit != "") ? "`%(title)." V_title_limit "s" : "`%(title)s"
If(V_filename_template="Title Only"){
	outOpt := "--output-na-placeholder " x x " -o " x prefix . titleExpr . suffix ".`%(ext)s" x
}else If(V_filename_template="Title + ID"){
	outOpt := "--output-na-placeholder " x x " -o " x prefix . titleExpr . "`%(id& [{}]|)s" suffix ".`%(ext)s" x
}else If(V_filename_template="Title + Tech/Spec"){
	; コーデック表記を分かりやすい略称へ統一する共通メタデータ置換
	codecReplace := " --replace-in-metadata " x "video:vcodec,acodec" x " " x "\..+" x " " x x
	              . " --replace-in-metadata " x "video:vcodec" x " " x "^avc1$" x " " x "H264" x
	              . " --replace-in-metadata " x "video:vcodec" x " " x "^(hev1|hvc1)$" x " " x "HEVC" x
	              . " --replace-in-metadata " x "video:vcodec" x " " x "^av01$" x " " x "AV1" x
	              . " --replace-in-metadata " x "video:vcodec" x " " x "^vp0?9$" x " " x "VP9" x
	              . " --replace-in-metadata " x "video:vcodec" x " " x "^vp0?8$" x " " x "VP8" x
	              . " --replace-in-metadata " x "video:acodec" x " " x "^mp4a$" x " " x "AAC" x
	              . " --replace-in-metadata " x "video:acodec" x " " x "^opus$" x " " x "Opus" x
	              . " --replace-in-metadata " x "video:acodec" x " " x "^vorbis$" x " " x "Vorbis" x
	If(isAudioExtract) {
		outOpt := "--output-na-placeholder " x x
		        . codecReplace
		        . " -o " x prefix . titleExpr . " [`%(acodec)s`%(abr& {:.0f}k|)s]`%(format_id&[{}]|)s`%(id&[{}]|)s" suffix ".`%(ext)s" x
	} else {
		specReplace := codecReplace
		             . " --replace-in-metadata " x "video:dynamic_range" x " " x "^SDR$" x " " x x
		             . " --replace-in-metadata " x "video:vcodec,acodec" x " " x "^none$" x " " x x
		outOpt := "--output-na-placeholder " x x
		        . specReplace
		        . " -o " x prefix . titleExpr . " [`%(resolution&{}|)s`%(fps& {}fps|)s`%(dynamic_range& {}|)s`%(vcodec& {}|)s`%(acodec&+{}|)s]`%(format_id&[{}]|)s`%(id&[{}]|)s" suffix ".`%(ext)s" x
	}
} else If (V_filename_template = "Custom (By Site)"){
	matchedTemplate := ""
	For idx, rule in SiteRulesList {
		if (!rule.Enabled || rule.Pattern = "")
			continue
		if RegExMatch(A_LoopField, "i)" . rule.Pattern, m) {
			matchedTemplate := rule.Template
			Loop, 9 {
				matchedTemplate := StrReplace(matchedTemplate, "{REGEX_" A_Index "}", m%A_Index%)
			}
			break
		}
	}
	
	if (matchedTemplate = "")
		matchedTemplate := titleExpr . "%(id& [{}]|)s"

	hasAffix := (prefix != "" || suffix != "")
	while RegExMatch(matchedTemplate, "s)\{IF_AFFIX:(.*?);;(.*?)\}", m) {
		chosen := hasAffix ? m1 : m2
		matchedTemplate := StrReplace(matchedTemplate, m, chosen,, 1)
	}
		
	if (V_title_limit != "") {
		matchedTemplate := StrReplace(matchedTemplate, "{LIMIT}", V_title_limit)
	} else {
		matchedTemplate := StrReplace(matchedTemplate, ".{LIMIT}", "")
		matchedTemplate := StrReplace(matchedTemplate, "{LIMIT}", "")
	}

	if InStr(matchedTemplate, "{PREFIX}") {
		matchedTemplate := StrReplace(matchedTemplate, "{PREFIX}", prefix)
	} else {
		matchedTemplate := prefix . matchedTemplate
	}
	
	if (SubStr(matchedTemplate, -6) != ".%(ext)s"){
		if InStr(matchedTemplate, "{SUFFIX}")
			matchedTemplate := StrReplace(matchedTemplate, "{SUFFIX}", suffix) . ".%(ext)s"
		else
			matchedTemplate .= suffix . ".%(ext)s"
	} else {
		bodyPart := SubStr(matchedTemplate, 1, StrLen(matchedTemplate) - 7)
		if InStr(bodyPart, "{SUFFIX}")
			bodyPart := StrReplace(bodyPart, "{SUFFIX}", suffix)
		else
			bodyPart .= suffix
		matchedTemplate := bodyPart . ".%(ext)s"
	}
	
	outOpt := "--output-na-placeholder " x x " -o " x matchedTemplate x
}

prm_filename := console_title " " outOpt
prm_options_per_URL := referer " " prm_filename ; 実行用（タイトル進捗表示あり）
prm_options_per_URL_clean := Trim(referer " " outOpt) ; 履歴記録用（タイトル進捗表示なし）
prm_options_per_URL_print := referer ; print用
}

Fu_aria2c_options(){
global
Gui,Submit,NoHide
If (V_aria2c = "Auto") {
    isExcluded := false
    For idx, item in Aria2ExcludeList {
        if (!item.Enabled || item.Pattern = "")
            continue
        if RegExMatch(A_LoopField, "i)" . item.Pattern) {
            isExcluded := true
            break
        }
    }
    if (!isExcluded) {
        aria2Exe := ResolveToolPath("aria2c.exe", Path_aria2c)
        if (aria2Exe != "") {
            aria2c_split := (V_aria2c_split != "") ? " -s " V_aria2c_split : ""
            aria2c:="--downloader " x aria2Exe x " --downloader-args " x "aria2c:-x 16 -k 1M -c --file-allocation=trunc" aria2c_split x
        } else {
            aria2c := ""
        }
    } else {
        aria2c := ""
    }
} else If (V_aria2c = "Always") {
    aria2Exe := ResolveToolPath("aria2c.exe", Path_aria2c)
    if (aria2Exe != "") {
        aria2c_split := (V_aria2c_split != "") ? " -s " V_aria2c_split : ""
        aria2c:="--downloader " x aria2Exe x " --downloader-args " x "aria2c:-x 16 -k 1M -c --file-allocation=trunc" aria2c_split x
    } else {
        aria2c := ""
    }
} else If (V_aria2c = "Off") {
    aria2c := ""
}
}

; aria2c が有効(Auto/Always)なのに未検出の場合に確認ダイアログを出す（続行=true, 中止=false）
CheckAria2cOrConfirm() {
    global V_aria2c, Path_aria2c
    if (V_aria2c = "Auto" || V_aria2c = "Always") {
        if (ResolveToolPath("aria2c.exe", Path_aria2c) = "") {
            Gui, 1:+OwnDialogs
            MsgBox, 52, aria2c Not Found, aria2c Mode is set to "%V_aria2c%", but aria2c.exe was not found.`n`nDownload using yt-dlp's built-in downloader instead?`n(Click "No" to open External Tool Paths)
            IfMsgBox, No
            {
                ShowToolPathsWindow()
                return false
            }
        }
    }
    return true
}

; cookies.txt のパスを解決（A_ScriptDir → DataDir の順で検索）
ResolveCookiesPath() {
    global DataDir
    if FileExist(A_ScriptDir "\cookies.txt")
        return A_ScriptDir "\cookies.txt"
    if (DataDir != A_ScriptDir && FileExist(DataDir "\cookies.txt"))
        return DataDir "\cookies.txt"
    return ""
}

; cookies.txt が選択されているのに未検出の場合に確認ダイアログを出す
; 戻り値: true=続行(あり) / "SKIP"=Cookieなしで続行 / false=中止
CheckCookiesOrConfirm() {
    global V_cookies, DataDir
    SkipCookiesOnce := false
    Gui, 1:Submit, NoHide
    if (V_cookies = "cookies.txt") {
        if (ResolveCookiesPath() = "") {
            Gui, 1:+OwnDialogs
            MsgBox, 52, cookies.txt Not Found, "cookies.txt" was selected, but the file was not found in:`n%A_ScriptDir%`n`nContinue without cookies?`n(Click "No" to open the application folder)
            IfMsgBox, No
            {
                Run, explorer.exe "%A_ScriptDir%"
                return false
            }
            return "SKIP"
        }
    }
    return true
}

; コンボボックスに高コントラストのキューバナーを設定する関数（普通のRGB指定: 0x747D92）
SetComboCueBanner(hwnd, text, colorRGB := 0x9DA3AD) {
    ; ComboBoxの内部EditコントロールのHWNDを取得 (GW_CHILD = 5)
    hEdit := DllCall("GetWindow", "Ptr", hwnd, "UInt", 5, "Ptr")
    if (hEdit)
        SetEditCueBanner(hEdit, text, colorRGB)
}



;擬似GroupBox作成関数
AddCustomGroupBox(x, y, w, h, tx, ty, title, textColor, borderColor, bgColor){
; 上・下・左・右の4辺を1pxのProgressバーで描画（+0x04000000 で兄弟コントロールの描画領域を保護）
Gui,Add,Progress, % "x" x " y" y " w" w " h1 +0x04000000 Background" borderColor
Gui,Add,Progress, % "x" x " y" (y + h) " w" w " h1 +0x04000000 Background" borderColor
Gui,Add,Progress, % "x" x " y" y " w1 h" h " +0x04000000 Background" borderColor
Gui,Add,Progress, % "x" (x + w) " y" y " w1 h" (h + 1) " +0x04000000 Background" borderColor
; タイトルテキストを枠線の上に配置
Gui,Font,% "c" textColor
Gui,Add,Text, % "x" (x + tx) " y" (y - ty) " Background" bgColor, % " " title " "
}


Fu_SanitizeFilenamePart(str) {
	if (str = "")
		return ""
	str := StrReplace(str,"\","￥")
	str := StrReplace(str,"/","／")
	str := StrReplace(str,":","：")
	str := StrReplace(str,"*","＊")
	str := StrReplace(str,"?","？")
	str := StrReplace(str,"""","”")
	str := StrReplace(str,"<","＜")
	str := StrReplace(str,">","＞")
	str := StrReplace(str,"|","｜")
	return str
}



; 履歴を一番上に追加する関数（上限件数制限・hwnd自動取得版）
AddComboHistory(ctrlVar, text, maxHistory := 20) {
if (text = "")
    return

; コントロール名から hwnd を自動取得する
GuiControlGet, hwnd, Hwnd, %ctrlVar%

; 1. すでに同じ項目が存在するか検索（完全一致）
SendMessage, 0x0158, -1, &text,, ahk_id %hwnd%
idx := ErrorLevel

; 2. 見つかった場合は削除
if (idx != 0xFFFFFFFF && idx >= 0) {
    SendMessage, 0x0144, %idx%, 0,, ahk_id %hwnd%
}

; 3. 一番上（0番目）に挿入
SendMessage, 0x014A, 0, &text,, ahk_id %hwnd%

; 4. 上限件数を超えた古い履歴を末尾から削除（CB_GETCOUNT = 0x0146, CB_DELETESTRING = 0x0144）
SendMessage, 0x0146, 0, 0,, ahk_id %hwnd%
count := ErrorLevel
while (count > maxHistory) {
    SendMessage, 0x0144, % (count - 1), 0,, ahk_id %hwnd%
    count--
}

; 5. 一番上の項目を選択状態にする
GuiControl, Choose, %ctrlVar%, 1

UpdateAllComboClearBtns() ; 
}


; ==============================================================================
; カスタムボタン作成関数（サブGUI・汎用GDI+アイコン・フォント完全固定版）
; ==============================================================================
AddCustomBtn(varName, options, gLabel, text, bgNormal, fgNormal, bgHover, fgHover, bgPress, fgPress, bgDis, fgDis, offX := 1, offY := 1, guiName := "1", fontOpt := "", fontName := "Segoe UI") {
    global
    local isIcon := (SubStr(text, 1, 1) = "@")
    Gui, %guiName%:Add, Progress, %options% Background%bgNormal% Disabled v%varName%_BG hwndhBg

    if (isIcon) {
        Gui, %guiName%:Add, Picture, %options% gCustomBtn_DummyClick v%varName%_TXT hwndhTxt
    } else {
        if (fontOpt != "")
            Gui, %guiName%:Font, %fontOpt%, %fontName%
        Gui, %guiName%:Add, Text, %options% BackgroundTrans Center 0x200 c%fgNormal% gCustomBtn_DummyClick v%varName%_TXT hwndhTxt, %text%
    }

    BlockDblClkCopy(hTxt)

    GuiControlGet, pos, %guiName%:Pos, %hTxt%
    hTxtHex := Format("0x{:x}", hTxt)

    btnObj := { Name: varName
              , GuiName: guiName
              , hBg: hBg
              , hTxt: hTxt
              , FontOpt: fontOpt
              , FontName: fontName
              , gLabel: gLabel
              , Enabled: true
              , IsIcon: isIcon
              , OrigX: posX, OrigY: posY, OrigW: posW, OrigH: posH
              , OffX: offX, OffY: offY
              , BgNormal: bgNormal, FgNormal: fgNormal
              , BgHover: bgHover,   FgHover: fgHover
              , BgPress: bgPress,   FgPress: fgPress
              , BgDis: bgDis,       FgDis: fgDis }

    if (isIcon) {
        btnObj.BmpNormal := CreateIconBitmap(posW, posH, bgNormal, fgNormal, text)
        btnObj.BmpHover  := CreateIconBitmap(posW, posH, bgHover,  fgHover,  text)
        btnObj.BmpPress  := CreateIconBitmap(posW, posH, bgPress,  fgPress,  text)
        btnObj.BmpDis    := CreateIconBitmap(posW, posH, bgDis,    fgDis,    text)
        GuiControl, %guiName%:, %hTxt%, % "HBITMAP:*" btnObj.BmpNormal
    }

    CustomButtons[varName] := btnObj
    CustomButtons[hTxt] := btnObj
    CustomButtons[hTxtHex] := btnObj

    ;hTxt の直後に hBg を最前面へ置くことで「見た目はhBgが上（文字が消えない）・クリック判定はhTxtが有効」にする
    DllCall("SetWindowPos", "Ptr", hTxt, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    DllCall("SetWindowPos", "Ptr", hBg,  "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

; ==============================================================================
; ボタンの有効/無効 切り替え関数
; ==============================================================================
SetCustomBtnEnable(varName, enable := true) {
    btn := CustomButtons[varName]
    if (!IsObject(btn))
        return
        
    btn.Enabled := enable
    UpdateBtnVisual(btn)
}

; ==============================================================================
; ボタンの見た目（色・位置・GDI+アイコン・フォント維持）を更新する共通関数
; ==============================================================================
UpdateBtnVisual(btn) {
    if (!IsObject(btn))
        return

    g := btn.GuiName
    if (!btn.Enabled) {
        bg := btn.BgDis, fg := btn.FgDis, bmp := btn.BmpDis
        newX := btn.OrigX, newY := btn.OrigY
    } else if (ActiveBtnHwnd && CustomButtons[ActiveBtnHwnd] = btn && HoverBtnHwnd = btn.hTxt) {
        bg := btn.BgPress, fg := btn.FgPress, bmp := btn.BmpPress
        newX := btn.OrigX + btn.OffX, newY := btn.OrigY + btn.OffY
    } else if (HoverBtnHwnd && CustomButtons[HoverBtnHwnd] = btn) {
        bg := btn.BgHover, fg := btn.FgHover, bmp := btn.BmpHover
        newX := btn.OrigX, newY := btn.OrigY
    } else {
        bg := btn.BgNormal, fg := btn.FgNormal, bmp := btn.BmpNormal
        newX := btn.OrigX, newY := btn.OrigY
    }

    GuiControl, % g ":+Background" bg, % btn.hBg
    if (btn.IsIcon) {
        GuiControl, %g%:, % btn.hTxt, % "HBITMAP:*" bmp
        GuiControl, % g ":Move", % btn.hBg, x%newX% y%newY%
        GuiControl, % g ":Move", % btn.hTxt, x%newX% y%newY%
    } else {
        ; FontOptが指定されている場合は色とフォントを同時に確定させる
        if (btn.FontOpt != "") {
            Gui, %g%:Font, % btn.FontOpt " c" fg, % btn.FontName
            GuiControl, %g%:Font, % btn.hTxt
        } else {
            GuiControl, % g ":+c" fg, % btn.hTxt
        }
        GuiControl, % g ":MoveDraw", % btn.hBg, x%newX% y%newY%
        GuiControl, % g ":MoveDraw", % btn.hTxt, x%newX% y%newY%
    }

    ;UpdateBtnVisual の末尾も同様に hTxt → hBg の順で最前面を維持する
    DllCall("SetWindowPos", "Ptr", btn.hTxt, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    DllCall("SetWindowPos", "Ptr", btn.hBg,  "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

; ==============================================================================
; Append / Replace モードに応じて Paste ボタンのラベルと色を更新する関数
; ==============================================================================
UpdatePasteBtnAppearance() {
    global CustomButtons, Opt_Append
    btn     := CustomButtons["BtnPaste"]
    dropBtn := CustomButtons["BtnPasteDrop"]
    if (!IsObject(btn))
        return

    if (Opt_Append) {
        GuiControl, 1:, % btn.hTxt, Paste +
        btn.BgNormal := "4E8D7C"
        btn.BgHover  := "5D9E8C"
        btn.BgPress  := "407768"
        if (IsObject(dropBtn)) {
            dropBtn.BgNormal := "437A6B"
            dropBtn.BgHover  := "5D9E8C"
            dropBtn.BgPress  := "38685B"
        }
    } else {
        GuiControl, 1:, % btn.hTxt, Paste
        btn.BgNormal := "808AA2"
        btn.BgHover  := "8D96AC"
        btn.BgPress  := "747D92"
        if (IsObject(dropBtn)) {
            dropBtn.BgNormal := "747D92"
            dropBtn.BgHover  := "8D96AC"
            dropBtn.BgPress  := "687083"
        }
    }

    UpdateBtnVisual(btn)
    if (IsObject(dropBtn))
        UpdateBtnVisual(dropBtn)
}


; ==============================================================================
; サブGUI破棄時に CustomButtons から該当GUIの登録を掃除する関数
; ==============================================================================
CleanupGuiButtons(guiName) {
    global CustomButtons
    toDelete := []
    For k, b in CustomButtons {
        if (IsObject(b) && b.GuiName = guiName) {
            ; Name = k のエントリでのみ1回だけHBITMAPを破棄する
            if (b.IsIcon && b.Name = k) {
                DllCall("DeleteObject", "Ptr", b.BmpNormal)
                DllCall("DeleteObject", "Ptr", b.BmpHover)
                DllCall("DeleteObject", "Ptr", b.BmpPress)
                DllCall("DeleteObject", "Ptr", b.BmpDis)
            }
            toDelete.Push(k)
        }
    }
    For _, k in toDelete
        CustomButtons.Delete(k)
}

; ==============================================================================
; 汎用 GDI+ アイコン（HBITMAP）生成関数（@GEAR / @EXPAND / @PENCIL 対応）
; ==============================================================================
CreateIconBitmap(w, h, hexBg, hexFg, iconType) {
    global GdipToken
    if (!GdipToken) {
        if !DllCall("GetModuleHandle", "Str", "gdiplus", "Ptr")
            DllCall("LoadLibrary", "Str", "gdiplus")
        VarSetCapacity(si, 24, 0), NumPut(1, si, 0, "UInt")
        DllCall("gdiplus\GdiplusStartup", "Ptr*", GdipToken, "Ptr", &si, "Ptr", 0)
    }

    tmpBg := "0x" hexBg
    tmpFg := "0x" hexFg
    argbBg := 0xFF000000 + tmpBg
    argbFg := 0xFF000000 + tmpFg

    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", w, "Int", h, "Int", 0, "Int", 0x26200A, "Ptr", 0, "Ptr*", pBitmap)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", pBitmap, "Ptr*", pGraphics)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", pGraphics, "Int", 4) ; AntiAlias

    DllCall("gdiplus\GdipGraphicsClear", "Ptr", pGraphics, "UInt", argbBg)
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbFg, "Ptr*", pBrush)

    minDim := (w < h) ? w : h
    cx := w / 2.0
    cy := h / 2.0

    if (iconType = "@GEAR") {
        rOuter := minDim * 0.31
        rRoot  := minDim * 0.255
        rHole  := minDim * 0.115

        teeth := 8
        ptsCount := teeth * 4
        VarSetCapacity(pts, ptsCount * 8, 0)
        pi := 3.141592653589793
        step := (2.0 * pi) / teeth

        Loop, %teeth% {
            baseAng := (A_Index - 1) * step
            a1 := baseAng - step * 0.17
            a2 := baseAng + step * 0.17
            a3 := baseAng + step * 0.31
            a4 := baseAng + step * 0.69

            idx := (A_Index - 1) * 4
            NumPut(cx + rOuter * Cos(a1), pts, (idx + 0) * 8,     "Float")
            NumPut(cy + rOuter * Sin(a1), pts, (idx + 0) * 8 + 4, "Float")
            NumPut(cx + rOuter * Cos(a2), pts, (idx + 1) * 8,     "Float")
            NumPut(cy + rOuter * Sin(a2), pts, (idx + 1) * 8 + 4, "Float")
            NumPut(cx + rRoot  * Cos(a3), pts, (idx + 2) * 8,     "Float")
            NumPut(cy + rRoot  * Sin(a3), pts, (idx + 2) * 8 + 4, "Float")
            NumPut(cx + rRoot  * Cos(a4), pts, (idx + 3) * 8,     "Float")
            NumPut(cy + rRoot  * Sin(a4), pts, (idx + 3) * 8 + 4, "Float")
        }

        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", pPath)
        DllCall("gdiplus\GdipAddPathPolygon", "Ptr", pPath, "Ptr", &pts, "Int", ptsCount)
        DllCall("gdiplus\GdipAddPathEllipse", "Ptr", pPath, "Float", cx - rHole, "Float", cy - rHole, "Float", rHole * 2, "Float", rHole * 2)
        DllCall("gdiplus\GdipFillPath", "Ptr", pGraphics, "Ptr", pBrush, "Ptr", pPath)
        DllCall("gdiplus\GdipDeletePath", "Ptr", pPath)

    } else if (iconType = "@EXPAND") {
        s := minDim * 0.25               ; 0.30 → 0.24 に縮小（ひと回りコンパクトに）
        stroke := Max(1.3, minDim * 0.06) ; 0.085 → 0.06 に細線化（スリムな印象に）
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)

        ; 左下の開いた枠線（上辺左半分 → 左辺 → 下辺 → 右辺下半分）
        VarSetCapacity(boxPts, 4 * 8, 0)
        NumPut(cx,     boxPts, 0,  "Float"), NumPut(cy - s, boxPts, 4,  "Float")
        NumPut(cx - s, boxPts, 8,  "Float"), NumPut(cy - s, boxPts, 12, "Float")
        NumPut(cx - s, boxPts, 16, "Float"), NumPut(cy + s, boxPts, 20, "Float")
        NumPut(cx + s, boxPts, 24, "Float"), NumPut(cy + s, boxPts, 28, "Float")
        DllCall("gdiplus\GdipDrawLines", "Ptr", pGraphics, "Ptr", pPen, "Ptr", &boxPts, "Int", 4)

        ; 右辺の下半分を補完
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", cx + s, "Float", cy + s, "Float", cx + s, "Float", cy)

        ; 右上へ向かう斜め線
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", cx - s * 0.1, "Float", cy + s * 0.1, "Float", cx + s, "Float", cy - s)

        ; 右上の矢じり（L字）
        head := s * 0.68
        VarSetCapacity(arrPts, 3 * 8, 0)
        NumPut(cx + s - head, arrPts, 0,  "Float"), NumPut(cy - s,        arrPts, 4,  "Float")
        NumPut(cx + s,        arrPts, 8,  "Float"), NumPut(cy - s,        arrPts, 12, "Float")
        NumPut(cx + s,        arrPts, 16, "Float"), NumPut(cy - s + head, arrPts, 20, "Float")
        DllCall("gdiplus\GdipDrawLines", "Ptr", pGraphics, "Ptr", pPen, "Ptr", &arrPts, "Int", 3)

        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)


    } else if (iconType = "@PASTE") {
        stroke := Max(1.3, minDim * 0.06)
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)

        bw := minDim * 0.44  ; ボードの幅
        bh := minDim * 0.52  ; ボードの高さ
        bx := cx - bw / 2.0 - 1.0
        by := cy - bh / 2.0 + minDim * 0.03 - 1.0

        cw := bw * 0.48      ; 上部クリップの幅
        ch := minDim * 0.11  ; 上部クリップの高さ
        clx := cx - cw / 2.0 - 1.0
        cly := by - ch * 0.55

        ; 1. 上部のクリップ部分（塗りつぶし）
        DllCall("gdiplus\GdipFillRectangle", "Ptr", pGraphics, "Ptr", pBrush, "Float", clx, "Float", cly, "Float", cw, "Float", ch)

        ; 2. クリップボードの外枠（クリップ部分と重ならないよう上部中央を開けて描画）
        VarSetCapacity(boardPts, 6 * 8, 0)
        NumPut(clx,      boardPts, 0,  "Float"), NumPut(by,      boardPts, 4,  "Float")
        NumPut(bx,       boardPts, 8,  "Float"), NumPut(by,      boardPts, 12, "Float")
        NumPut(bx,       boardPts, 16, "Float"), NumPut(by + bh, boardPts, 20, "Float")
        NumPut(bx + bw,  boardPts, 24, "Float"), NumPut(by + bh, boardPts, 28, "Float")
        NumPut(bx + bw,  boardPts, 32, "Float"), NumPut(by,      boardPts, 36, "Float")
        NumPut(clx + cw, boardPts, 40, "Float"), NumPut(by,      boardPts, 44, "Float")
        DllCall("gdiplus\GdipDrawLines", "Ptr", pGraphics, "Ptr", pPen, "Ptr", &boardPts, "Int", 6)

        ; 3. ボード内のテキスト風横線（2本）
        lx1 := bx + bw * 0.25
        lx2 := bx + bw * 0.75
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", lx1, "Float", by + bh * 0.44, "Float", lx2, "Float", by + bh * 0.44)
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", lx1, "Float", by + bh * 0.68, "Float", lx2 - bw * 0.12, "Float", by + bh * 0.68)

        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)
    } else if (iconType = "@SWITCH") {
        stroke := Max(1.3, minDim * 0.06)
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)

        ; 後ろの大きいウィンドウ枠（右上）
        s1 := minDim * 0.27
        DllCall("gdiplus\GdipDrawRectangle", "Ptr", pGraphics, "Ptr", pPen, "Float", cx - s1 * 0.4, "Float", cy - s1 * 1.1, "Float", s1 * 1.5, "Float", s1 * 1.3)

        ; 前の小さいウィンドウ枠（左下・背景色で塗りつぶしてから枠線を描画）
        s2 := minDim * 0.18
        rx := cx - s1 * 1.1
        ry := cy - s1 * 0.1
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbBg, "Ptr*", pBgBrush)
        DllCall("gdiplus\GdipFillRectangle", "Ptr", pGraphics, "Ptr", pBgBrush, "Float", rx, "Float", ry, "Float", s2 * 1.4, "Float", s2 * 1.2)
        DllCall("gdiplus\GdipDrawRectangle", "Ptr", pGraphics, "Ptr", pPen, "Float", rx, "Float", ry, "Float", s2 * 1.4, "Float", s2 * 1.2)

        DllCall("gdiplus\GdipDeleteBrush", "Ptr", pBgBrush)
        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)

    } else if (iconType = "@INFO") {
        stroke := Max(1.3, minDim * 0.06)
        r := minDim * 0.30
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)

        ; 外側の円
        DllCall("gdiplus\GdipDrawEllipse", "Ptr", pGraphics, "Ptr", pPen, "Float", cx - r, "Float", cy - r, "Float", r * 2, "Float", r * 2)

        ; 「i」の点（上・大きめ）と縦棒（下・太めのペンまたは塗りつぶし矩形でBold表現）
        boldW := Max(2.2, minDim * 0.095)
        dotR  := boldW * 0.62
        DllCall("gdiplus\GdipFillEllipse", "Ptr", pGraphics, "Ptr", pBrush, "Float", cx - dotR, "Float", cy - r * 0.46 - dotR, "Float", dotR * 2, "Float", dotR * 2)
        DllCall("gdiplus\GdipFillRectangle", "Ptr", pGraphics, "Ptr", pBrush, "Float", cx - boldW / 2.0, "Float", cy - r * 0.12, "Float", boldW, "Float", r * 0.66)

        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)


    } else if (iconType = "@FOLDER") {
        stroke := Max(1.3, minDim * 0.06)
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)

        fw := minDim * 0.54
        fh := minDim * 0.42
        fx := cx - fw / 2.0
        fy := cy - fh / 2.0 + minDim * 0.02
        tabW := fw * 0.42
        tabH := fh * 0.22

        ; フォルダ外枠（7頂点の多角形）
        VarSetCapacity(fPts, 7 * 8, 0)
        NumPut(fx,        fPts, 0,  "Float"), NumPut(fy - tabH, fPts, 4,  "Float")
        NumPut(fx + tabW, fPts, 8,  "Float"), NumPut(fy - tabH, fPts, 12, "Float")
        NumPut(fx + tabW + tabH * 0.7, fPts, 16, "Float"), NumPut(fy, fPts, 20, "Float")
        NumPut(fx + fw,   fPts, 24, "Float"), NumPut(fy,        fPts, 28, "Float")
        NumPut(fx + fw,   fPts, 32, "Float"), NumPut(fy + fh,   fPts, 36, "Float")
        NumPut(fx,        fPts, 40, "Float"), NumPut(fy + fh,   fPts, 44, "Float")
        NumPut(fx,        fPts, 48, "Float"), NumPut(fy - tabH, fPts, 52, "Float")
        DllCall("gdiplus\GdipDrawLines", "Ptr", pGraphics, "Ptr", pPen, "Ptr", &fPts, "Int", 7)

        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)
    } else if (iconType = "@PLAY") {
        ; 視覚的な重心を合わせるため、幾何学中心(cx)よりわずかに右へオフセット
        s := minDim * 0.22
        offsetX := s * 0.10
        ; 角の丸み（太めのペンで輪郭を丸く塗りつぶす）
        roundStroke := Max(2.0, minDim * 0.08)

        VarSetCapacity(playPts, 3 * 8, 0)
        NumPut(cx - s * 0.75 + offsetX, playPts, 0,  "Float"), NumPut(cy - s * 0.90, playPts, 4,  "Float")
        NumPut(cx + s * 0.95 + offsetX, playPts, 8,  "Float"), NumPut(cy,            playPts, 12, "Float")
        NumPut(cx - s * 0.75 + offsetX, playPts, 16, "Float"), NumPut(cy + s * 0.90, playPts, 20, "Float")

        ; 1. 内部を塗りつぶし
        DllCall("gdiplus\GdipFillPolygon", "Ptr", pGraphics, "Ptr", pBrush, "Ptr", &playPts, "Int", 3, "Int", 0)

        ; 2. 同じ色の丸角ペンで外周をなぞり、3つの頂点を滑らかに丸める
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", roundStroke, "Int", 2, "Ptr*", pPen)
        DllCall("gdiplus\GdipSetLineJoin", "Ptr", pPen, "Int", 2) ; 2 = LineJoinRound（角を丸くする）
        DllCall("gdiplus\GdipDrawPolygon", "Ptr", pGraphics, "Ptr", pPen, "Ptr", &playPts, "Int", 3)
        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)
    } else if (iconType = "@MENU") {
        stroke := Max(1.4, minDim * 0.065)
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)
        DllCall("gdiplus\GdipSetPenStartCap", "Ptr", pPen, "Int", 2) ; 2 = LineCapRound
        DllCall("gdiplus\GdipSetPenEndCap",   "Ptr", pPen, "Int", 2) ; 2 = LineCapRound

        lineW := minDim * 0.46
        gapY  := minDim * 0.165
        x1    := cx - lineW / 2.0
        x2    := cx + lineW / 2.0

        ; 上・中・下の3本線を描画
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", x1, "Float", cy - gapY, "Float", x2, "Float", cy - gapY)
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", x1, "Float", cy,        "Float", x2, "Float", cy)
        DllCall("gdiplus\GdipDrawLine", "Ptr", pGraphics, "Ptr", pPen, "Float", x1, "Float", cy + gapY, "Float", x2, "Float", cy + gapY)

        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)
    } else if (iconType = "@REFRESH") {
        stroke := Max(1.4, minDim * 0.065)
        r := minDim * 0.25
        DllCall("gdiplus\GdipCreatePen1", "UInt", argbFg, "Float", stroke, "Int", 2, "Ptr*", pPen)
        DllCall("gdiplus\GdipSetPenStartCap", "Ptr", pPen, "Int", 2) ; LineCapRound
        DllCall("gdiplus\GdipSetPenEndCap",   "Ptr", pPen, "Int", 2) ; LineCapRound

        ; 290度分の円弧を描画（右上を少し開ける）
        DllCall("gdiplus\GdipDrawArc", "Ptr", pGraphics, "Ptr", pPen, "Float", cx - r, "Float", cy - r, "Float", r * 2, "Float", r * 2, "Float", -25.0, "Float", 295.0)

        ; 矢じり（円弧の終点・右上付近）
        pi := 3.141592653589793
        endRad := (-90.0) * pi / 180.0
        ax := cx + r * Cos(endRad)
        ay := cy + r * Sin(endRad)
        arr := r * 0.48

        VarSetCapacity(refArrPts, 3 * 8, 0)
        NumPut(ax - arr * 0.9, refArrPts, 0,  "Float"), NumPut(ay - arr * 0.65, refArrPts, 4,  "Float")
        NumPut(ax + arr * 0.1, refArrPts, 8,  "Float"), NumPut(ay,              refArrPts, 12, "Float")
        NumPut(ax - arr * 0.85, refArrPts, 16, "Float"), NumPut(ay + arr * 0.7,  refArrPts, 20, "Float")
        DllCall("gdiplus\GdipDrawLines", "Ptr", pGraphics, "Ptr", pPen, "Ptr", &refArrPts, "Int", 3)

        DllCall("gdiplus\GdipDeletePen", "Ptr", pPen)
}

    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", pBitmap, "Ptr*", hBitmap, "UInt", argbBg)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", pBrush)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", pGraphics)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", pBitmap)

    return hBitmap
}


; ==============================================================================
; カスタムボタンの基準位置（リサイズ時用）を更新する関数
; ==============================================================================
MoveCustomBtn(varName, newX, newY) {
    btn := CustomButtons[varName]
    if (!IsObject(btn))
        return
    btn.OrigX := newX
    btn.OrigY := newY
    UpdateBtnVisual(btn)
}

; ==============================================================================
; マウス移動時の処理（ホバー＆ドラッグ中押下判定）
; ==============================================================================
WM_MOUSEMOVE(wParam, lParam, msg, hwnd) {
    global CustomTooltips, ComboClearMap, ActiveClearHwnd, ActiveBtnHwnd, HoverBtnHwnd, CustomButtons
         , PendingTipHwnd, ActiveTipHwnd, SuppressTipHwnd, LastTipHideTick, LastMoveHwnd
    static TME_LEAVE := 0x2, HoverClearHwnd := 0, IsClearPressedVis := false
         , ReshowWindowMs := 500

    ; ★最適化：ドラッグ中ではなく、かつ前回と同じコントロール上の移動なら即終了
    if (!ActiveClearHwnd && !ActiveBtnHwnd && hwnd = LastMoveHwnd)
        return
    LastMoveHwnd := hwnd

    ; TrackMouseEvent は登録対象（ツールチップ・クリアボタン・カスタムボタン）の時だけ呼ぶ
    isTarget := CustomTooltips.HasKey(hwnd)
             || (IsObject(ComboClearMap) && ComboClearMap.HasKey(hwnd))
             || CustomButtons.HasKey(hwnd)
    if (isTarget) {
        VarSetCapacity(TME, 16, 0)
        NumPut(16, TME, 0, "UInt")
        NumPut(TME_LEAVE, TME, 4, "UInt")
        NumPut(hwnd, TME, 8, "Ptr")
        DllCall("TrackMouseEvent", "Ptr", &TME)
    }

    ; ★汎用ツールチップの表示・ディレイ・ウォームアップ制御
    if (CustomTooltips.HasKey(hwnd)) {
        if (SuppressTipHwnd != hwnd) {
            SuppressTipHwnd := 0

            if (ActiveTipHwnd != hwnd && PendingTipHwnd != hwnd) {
                isWarm := (ActiveTipHwnd != 0) || (LastTipHideTick > 0 && (A_TickCount - LastTipHideTick) <= ReshowWindowMs)

                if (ActiveTipHwnd) {
                    HideCustomTooltip(ActiveTipHwnd)
                    ActiveTipHwnd := 0
                }
                SetTimer, OnShowDelayedTooltip, Off
                PendingTipHwnd := hwnd

                delay := isWarm ? 0 : CustomTooltips[hwnd].Delay
                if (delay <= 0) {
                    Gosub, OnShowDelayedTooltip
                } else {
                    SetTimer, OnShowDelayedTooltip, % "-" delay
                }
            }
        }
    } else {
        SuppressTipHwnd := 0
        if (ActiveTipHwnd || PendingTipHwnd) {
            SetTimer, OnShowDelayedTooltip, Off
            PendingTipHwnd := 0
            if (ActiveTipHwnd) {
                HideCustomTooltip(ActiveTipHwnd)
                ActiveTipHwnd := 0
                LastTipHideTick := A_TickCount
            }
        }
    }

    ; クリアボタンをドラッグ中の視覚切り替え
    if (ActiveClearHwnd) {
        MouseGetPos,,,, ctrlUnderMouse, 2
        shouldPress := (ctrlUnderMouse = ActiveClearHwnd)
        if (shouldPress != IsClearPressedVis) {
            info := ComboClearMap[ActiveClearHwnd]
            bmp := shouldPress ? info.hBmpPress : info.hBmpNormal
            GuiControl, 1:, %ActiveClearHwnd%, % "HBITMAP:*" bmp
            IsClearPressedVis := shouldPress
        }
        return
    }
    IsClearPressedVis := false

    ; ComboBoxクリアボタン（×）の通常ホバー判定
    newClearHover := (IsObject(ComboClearMap) && ComboClearMap.HasKey(hwnd)) ? hwnd : 0
    if (newClearHover != HoverClearHwnd) {
        if (HoverClearHwnd && ComboClearMap.HasKey(HoverClearHwnd)) {
            prevClear := ComboClearMap[HoverClearHwnd]
            GuiControl, 1:, %HoverClearHwnd%, % "HBITMAP:*" prevClear.hBmpNormal
        }
        if (newClearHover) {
            currClear := ComboClearMap[newClearHover]
            GuiControl, 1:, %newClearHover%, % "HBITMAP:*" currClear.hBmpHover
        }
        HoverClearHwnd := newClearHover
    }

    ; カスタムボタンをドラッグ中の視覚切り替え
    if (ActiveBtnHwnd) {
        btn := CustomButtons[ActiveBtnHwnd]
        if (IsObject(btn) && btn.Enabled) {
            VarSetCapacity(pt, 8, 0), DllCall("GetCursorPos", "Ptr", &pt)
            VarSetCapacity(rc, 16, 0), DllCall("GetWindowRect", "Ptr", btn.hTxt, "Ptr", &rc)
            isInside := (NumGet(pt, 0, "Int") >= NumGet(rc, 0, "Int") && NumGet(pt, 0, "Int") <= NumGet(rc, 8, "Int")
                      && NumGet(pt, 4, "Int") >= NumGet(rc, 4, "Int") && NumGet(pt, 4, "Int") <= NumGet(rc, 12, "Int"))
            newHover := isInside ? btn.hTxt : 0
            if (newHover != HoverBtnHwnd) {
                HoverBtnHwnd := newHover
                UpdateBtnVisual(btn)
            }
        }
        return
    }

    ; 通常時のカスタムボタン用ホバー判定
    currBtn := CustomButtons[hwnd]
    newHoverHwnd := (IsObject(currBtn) && currBtn.Enabled) ? hwnd : 0

    if (newHoverHwnd != HoverBtnHwnd) {
        prevBtn := CustomButtons[HoverBtnHwnd]
        HoverBtnHwnd := newHoverHwnd

        if (IsObject(prevBtn))
            UpdateBtnVisual(prevBtn)
        if (IsObject(currBtn) && currBtn.Enabled)
            UpdateBtnVisual(currBtn)
    }
}

; ==============================================================================
; マウス離脱時の処理（ホバー解除）
; ==============================================================================
WM_MOUSELEAVE(wParam, lParam, msg, hwnd) {
    global CustomTooltips, ComboClearMap, PendingTipHwnd, ActiveTipHwnd, SuppressTipHwnd, LastTipHideTick, LastMoveHwnd
    if (LastMoveHwnd = hwnd)
        LastMoveHwnd := 0 ;再入場時に WM_MOUSEMOVE がスキップされないようリセット

    ; ★汎用ツールチップの非表示・タイマーキャンセル
    if (CustomTooltips.HasKey(hwnd)) {
        if (SuppressTipHwnd = hwnd)
            SuppressTipHwnd := 0
        if (PendingTipHwnd = hwnd) {
            SetTimer, OnShowDelayedTooltip, Off
            PendingTipHwnd := 0
        }
        if (ActiveTipHwnd = hwnd) {
            HideCustomTooltip(hwnd)
            ActiveTipHwnd := 0
            LastTipHideTick := A_TickCount
        }
    }


    ;ComboBoxクリアボタン（×）からマウスが離れたら通常色に戻す
    if (IsObject(ComboClearMap) && ComboClearMap.HasKey(hwnd)) {
        info := ComboClearMap[hwnd]
        GuiControl, 1:, %hwnd%, % "HBITMAP:*" info.hBmpNormal
        return
    }

    if (!HoverBtnHwnd)
        return

    prevBtn := CustomButtons[HoverBtnHwnd]
    if (IsObject(prevBtn) && prevBtn = CustomButtons[hwnd]) {
        HoverBtnHwnd := 0
        UpdateBtnVisual(prevBtn)
    }
}

; ==============================================================================
; マウス押下時の処理（押下エフェクト適用＆キャプチャ開始）
; ==============================================================================
WM_LBUTTONDOWN(wParam, lParam, msg, hwnd) {
    global ComboClearMap, ActiveClearHwnd, PendingTipHwnd, ActiveTipHwnd, SuppressTipHwnd
    if (ActiveTipHwnd || PendingTipHwnd) {
        SetTimer, OnShowDelayedTooltip, Off
        PendingTipHwnd := 0
        if (ActiveTipHwnd) {
            HideCustomTooltip(ActiveTipHwnd)
            ActiveTipHwnd := 0
        }
    }
    if (CustomTooltips.HasKey(hwnd))
        SuppressTipHwnd := hwnd
    if (IsObject(ComboClearMap) && ComboClearMap.HasKey(hwnd)) {
        info := ComboClearMap[hwnd]
        if (DllCall("IsWindowEnabled", "Ptr", info.hCombo)) {
            ActiveClearHwnd := hwnd
            GuiControl, 1:, %hwnd%, % "HBITMAP:*" info.hBmpPress
            DllCall("SetCapture", "Ptr", hwnd)
        }
        return 0
    }
    ; （以下、既存のカスタムボタン用処理はそのまま）
    btn := CustomButtons[hwnd]
    if (!IsObject(btn) || !btn.Enabled)
        return
        
    ActiveBtnHwnd := hwnd
    UpdateBtnVisual(btn)
    
    DllCall("SetCapture", "Ptr", hwnd)
}

WM_LBUTTONDBLCLK(wParam, lParam, msg, hwnd) {
    global CustomButtons, ComboClearMap
    ; カスタムボタンまたはクリアボタン上のダブルクリックなら、OS標準処理（クリップボードコピー）を止めて押下処理へ回す
    if (CustomButtons.HasKey(hwnd) || (IsObject(ComboClearMap) && ComboClearMap.HasKey(hwnd))) {
        WM_LBUTTONDOWN(wParam, lParam, msg, hwnd)
        return 0
    }
}


; ==============================================================================
; マウス解放時の処理（押下エフェクト解除＆クリア実行・高DPIスケーリング対応版）
; ==============================================================================
WM_LBUTTONUP(wParam, lParam, msg, hwnd) {
    global ComboClearMap, ActiveClearHwnd, ActiveBtnHwnd, HoverBtnHwnd, CustomButtons

    if (ActiveClearHwnd) {
        DllCall("ReleaseCapture")
        hTarget := ActiveClearHwnd
        ActiveClearHwnd := 0

        info := ComboClearMap[hTarget]
        GuiControl, 1:, %hTarget%, % "HBITMAP:*" info.hBmpNormal ; ★必ず通常状態に戻す

        MouseGetPos,,,, ctrlUnderMouse, 2
        if (ctrlUnderMouse = hTarget && DllCall("IsWindowEnabled", "Ptr", info.hCombo)) {
            ctrlVar := info.ctrlVar
            GuiControl, 1:Choose, %ctrlVar%, 1
            GuiControl, 1:Text, %ctrlVar%,
            GuiControl, 1:Hide, % info.hTxt
            GuiControl, 1:Focus, %ctrlVar%
        }
        return 0
    }

    if (!ActiveBtnHwnd)
        return
        
    DllCall("ReleaseCapture")
    btn := CustomButtons[ActiveBtnHwnd]
    ActiveBtnHwnd := 0
    
    if (!IsObject(btn) || !btn.Enabled)
        return

    ; 現在のマウスカーソル位置（スクリーン物理座標）とボタンの画面上の矩形を比較
    VarSetCapacity(pt, 8, 0)
    DllCall("GetCursorPos", "Ptr", &pt)
    mx := NumGet(pt, 0, "Int")
    my := NumGet(pt, 4, "Int")

    VarSetCapacity(rc, 16, 0)
    DllCall("GetWindowRect", "Ptr", btn.hTxt, "Ptr", &rc)
    isInside := (mx >= NumGet(rc, 0, "Int") && mx <= NumGet(rc, 8, "Int")
              && my >= NumGet(rc, 4, "Int") && my <= NumGet(rc, 12, "Int"))

    HoverBtnHwnd := isInside ? btn.hTxt : 0
    UpdateBtnVisual(btn)
    
    if (isInside && IsLabel(btn.gLabel)) {
        SetTimer, % btn.gLabel, -1
    }
}

EscapeForBatch(str) {
	; 0. 改行はスペースに正規化（バッチの行構造を壊さない）
	str := RegExReplace(str, "\R", " ")

	; 1. 「%」はクォート内外問わず「%%」に置換
	str := StrReplace(str, "%", "%%")

	; 2. ダブルクォーテーション外にある ^ & | < > を「^」でエスケープ
	out := ""
	inQuote := false
	Loop, Parse, str
	{
		ch := A_LoopField
		if (ch = """") {
			inQuote := !inQuote
			out .= ch
		} else if (!inQuote && InStr("&|^<>", ch)) {
			out .= "^" . ch
		} else {
			out .= ch
		}
	}
	return out
}

; ==============================================================================
; バージョン情報表示ウィンドウ作成関数（パス・更新日時表示対応版）
; ==============================================================================
ShowVersionWindow(guiName, winTitle, iconPath, exePath := "", args := "", presetText := "") {
	global
	local outText, editW, editH, btnY, fileModTime, headerInfo

	CurrentVerGui := guiName ; SetTimer経由のボタン操作でもGUI名を参照できるように保存

	iconApplied := false
	If HasExeIcon(iconPath) {
		try {
			Menu, tray, icon, %iconPath%, 1
			iconApplied := true
		}
	}
	If (!iconApplied && FileExist(A_ScriptDir "\resources\exe.ico")) {
		try {
			Menu, tray, icon, %A_ScriptDir%\resources\exe.ico
			iconApplied := true
		}
	}
	If (!iconApplied && FileExist(A_ScriptDir "\resources\Main.ico")) {
		try Menu, tray, icon, %A_ScriptDir%\resources\Main.ico
	}

	If (exePath != "") {
		outText := RunAndCaptureOutput(exePath, args)
		outText := Trim(RegExReplace(outText, "(?<!`r)`n", "`r`n"), " `t`r`n")
		FileGetTime, fileModTime, %exePath%, M
		FormatTime, fileModTime, %fileModTime%, yyyy-MM-dd HH:mm
		headerInfo := "Path: " exePath "   (Modified: " fileModTime ")"
	} else {
		outText := presetText
		headerInfo := "Path: " A_ScriptFullPath
	}

	HideAllCustomTooltips()
	Gui, 1:+Disabled
	Gui, %guiName%:New, +Owner1 +Resize +MinSize500x300 +LabelVersionWinGui, %winTitle%
	Gui, %guiName%:Color, 414756, 272C3A

	Gui, %guiName%:Font, s11 normal cAAB4BC, Segoe UI
	Gui, %guiName%:Add, Text, vV_%guiName%_Path x20 y4 w900 h22 +0x4000, %headerInfo%

	Gui, %guiName%:Font, s13 cE9EEF4, Segoe UI
	Gui, %guiName%:Add, Edit, vV_%guiName%_Edit hwndH_sub_gui x15 y29 w900 h429 ReadOnly -WantReturn, %outText%

	AddCustomBtn("BtnVerCopy",  "x715 y475 w95 h34", "VersionWinCopy",     "Copy",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, guiName, "w600 s12")
	AddCustomBtn("BtnVerClose", "x820 y475 w95 h34", "VersionWinGuiClose", "Close", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, guiName, "w600 s12")

	showOpts := GetWindowShowOpts(guiName, 930, 525)
	Gui, %guiName%:Show, %showOpts%
	ApplyWindowPos(guiName, guiName)
	return

VersionWinGuiSize:
	If (A_EventInfo = 1)
		return
	pathW := A_GuiWidth - 40
	editW := A_GuiWidth - 30
	editH := A_GuiHeight - 96
	btnY  := A_GuiHeight - 48
	GuiControl, %CurrentVerGui%:Move, V_%CurrentVerGui%_Path, % "w" pathW
	GuiControl, %CurrentVerGui%:Move, V_%CurrentVerGui%_Edit, % "w" editW " h" editH
	MoveCustomBtn("BtnVerCopy",  A_GuiWidth - 215, btnY)
	MoveCustomBtn("BtnVerClose", A_GuiWidth - 110, btnY)
return


VersionWinCopy:
	GuiControlGet, verText, %CurrentVerGui%:, V_%CurrentVerGui%_Edit
	Clipboard := Trim(verText, " `r`n")
	ToolTip,Version info copied to clipboard.
	SetTimer, RemoveVersionToolTip, -1500
return

RemoveVersionToolTip:
	ToolTip
return

VersionWinGuiClose:
VersionWinGuiEscape:
	SaveWindowPos(CurrentVerGui, CurrentVerGui)
	CleanupGuiButtons(CurrentVerGui)
	If FileExist(A_ScriptDir "\resources\Main.ico")
		Menu,tray,icon,%A_ScriptDir%\resources\Main.ico
	Gui, 1:-Disabled
	Gui, %CurrentVerGui%:Destroy
	Gui, 1:Show
return
}

; ==============================================================================
; パラメーター編集用サブGUI作成関数（Format/Single Lineトグル・横スクロール対応版）
; ==============================================================================
ShowParamEditWindow(currentParams) {
	global

	; 初期表示時にすでに改行が含まれているかどうかを判定
	IsParamEditFormatted := InStr(currentParams, "`n") ? true : false
	initFormatBtnText := IsParamEditFormatted ? "Single Line" : "Format"

	; メインGUIを無効化してモーダル化（背後での誤操作防止）
	HideAllCustomTooltips()
	Gui, 1:+Disabled

	; +Owner1 を指定するとタスクバーに別アイコンが出ず、常にメインGUIの手前に表示される
	Gui, ParamEdit:New, +Owner1 +Resize +MinSize500x300 +LabelParamEditGui, Edit Custom Parameters
	Gui, ParamEdit:Color, 414756, 272C3A
	Gui, ParamEdit:Font, s13 cE9EEF4, Segoe UI

	;-Wrap HScroll と手動編集検知（gOnParamEditChange）を追加
	Gui, ParamEdit:Add, Edit, vV_ParamEdit_Box hwndH_sub_gui gOnParamEditChange x15 y15 w800 h400 WantReturn -Wrap HScroll, %currentParams%

	; カスタムボタンの配置（左下にFormat/Single Line、右下にSave / Cancel）
	AddCustomBtn("BtnParamFormat", "x15 y425 w110 h34", "ParamEditFormat",   initFormatBtnText, "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ParamEdit", "s12 w600")
	AddCustomBtn("BtnParamSave",   "x615 y425 w95 h34", "ParamEditSave",     "Save",            "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ParamEdit", "s12 w600")
	AddCustomBtn("BtnParamCancel", "x720 y425 w95 h34", "ParamEditGuiClose", "Cancel",          "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ParamEdit", "s12 w600")

	showOpts := GetWindowShowOpts("ParamEdit", 830, 475)
	Gui, ParamEdit:Show, %showOpts%
	ApplyWindowPos("ParamEdit", "ParamEdit")
	return

; ウィンドウサイズ変更時の自動レイアウト調整
ParamEditGuiSize:
	If (A_EventInfo = 1)
		return
	editW := A_GuiWidth - 30
	editH := A_GuiHeight - 75
	btnY  := A_GuiHeight - 48
	GuiControl, ParamEdit:Move, V_ParamEdit_Box, % "w" editW " h" editH
	MoveCustomBtn("BtnParamFormat", 15, btnY)
	MoveCustomBtn("BtnParamSave",   A_GuiWidth - 215, btnY)
	MoveCustomBtn("BtnParamCancel", A_GuiWidth - 110, btnY)
return

; 手動編集時の状態同期（1行状態でユーザーが手動改行したらボタンを Single Line に切り替える）
OnParamEditChange:
	Gui, ParamEdit:Submit, NoHide
	hasNewline := InStr(V_ParamEdit_Box, "`n") ? true : false
	if (hasNewline != IsParamEditFormatted) {
		IsParamEditFormatted := hasNewline
		GuiControl, ParamEdit:, BtnParamFormat_TXT, % (IsParamEditFormatted ? "Single Line" : "Format")
	}
return

; Format / Single Line トグルボタン
ParamEditFormat:
	Gui, ParamEdit:Submit, NoHide
	If (!IsParamEditFormatted) {
		; --- 1行表示 → オプションごと改行整形へ切り替え ---
		formatted := FormatCliArgs(V_ParamEdit_Box)
		; 冒頭に URL や yt-dlp.exe がある場合も次の行へ改行
		formatted := RegExReplace(formatted, "^((?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp))\s+(""https?://[^""]+"")", "$1`r`n$2")
		GuiControl, ParamEdit:, V_ParamEdit_Box, %formatted%
		GuiControl, ParamEdit:, BtnParamFormat_TXT, Single Line
		IsParamEditFormatted := true
	} Else {
		; --- 改行整形表示 → 1行表示へ戻す（Save時と同じクリーンな1行化） ---
		singleLine := Trim(RegExReplace(V_ParamEdit_Box, "\R+", " "))
		singleLine := RegExReplace(singleLine, "\s{2,}", " ")
		GuiControl, ParamEdit:, V_ParamEdit_Box, %singleLine%
		GuiControl, ParamEdit:, BtnParamFormat_TXT, Format
		IsParamEditFormatted := false
	}
	PostMessage, 0x00B1, 0, 0,, ahk_id %H_sub_gui%
return

; Saveボタン押下時：1行に整形してメインGUIのコンボボックスへ反映
ParamEditSave:
	Gui, ParamEdit:Submit, NoHide
	cleanedParams := RegExReplace(V_ParamEdit_Box, "\R+", " ")
	cleanedParams := Fu_NormalizeCliChars(cleanedParams)
	
	GuiControl, 1:Text, V_custom_cmd, %cleanedParams%
	UpdateAllComboClearBtns()
	Gosub, ParamEditGuiClose
return

; サブGUIを閉じるときの共通終了処理（メインGUIのロック解除を忘れないよう一元化）
ParamEditGuiClose:
ParamEditGuiEscape:
	SaveWindowPos("ParamEdit", "ParamEdit")
	CleanupGuiButtons("ParamEdit")
	Gui, 1:-Disabled
	Gui, ParamEdit:Destroy
	Gui, 1:Show
return
}

; ==============================================================================
; コマンド引数を1オプションごとに改行整形する関数（クォート保護対応）
; ==============================================================================
FormatCliArgs(str) {
	; 既存の改行を一旦スペースに統一
	str := Trim(RegExReplace(str, "\R+", " "))
	if (str = "")
		return ""

	out := ""
	inQuote := false
	len := StrLen(str)

	Loop, %len% {
		ch := SubStr(str, A_Index, 1)
		prevCh := (A_Index > 1) ? SubStr(str, A_Index - 1, 1) : ""
		nextCh := (A_Index < len) ? SubStr(str, A_Index + 1, 1) : ""

		; ダブルクォーテーションの開閉状態を追跡
		if (ch = """") {
			inQuote := !inQuote
			out .= ch
			continue
		}

		; クォート外で「スペースの直後にハイフン（オプション開始）」が来たら改行に変換
		if (!inQuote && ch = " " && nextCh = "-") {
			; 連続スペースはスキップしつつ、直前が改行でなければ改行を挿入
			if (SubStr(out, 0) != "`n")
				out .= "`r`n"
			continue
		}

		; クォート外の余分な連続スペースを1つに圧縮
		if (!inQuote && ch = " " && prevCh = " ")
			continue

		out .= ch
	}
	return Trim(out, " `r`n")
}

; ==============================================================================
; コマンドプレビュー用サブGUI作成関数（Format / Unformat トグル対応版）
; ==============================================================================
ShowCmdPreviewWindow(cmdText) {
	global

	IsCmdPreviewFormatted := false ;現在の表示状態（false=1行表示 / true=改行整形済み）

	HideAllCustomTooltips()
	Gui, 1:+Disabled
	Gui, CmdPreview:New, +Owner1 +Resize +MinSize500x300 +LabelCmdPreviewGui, Preview Command
	Gui, CmdPreview:Color, 414756, 272C3A
	Gui, CmdPreview:Font, s13 cE9EEF4, Segoe UI

		Gui, CmdPreview:Add, Edit, vV_CmdPreview_Box hwndH_sub_gui x15 y15 w900 h450 ReadOnly -WantReturn -Wrap HScroll, %cmdText%

	; カスタムボタンの配置（Format / Copy / Close）
	AddCustomBtn("BtnPrevFormat", "x15 y475 w110 h34",  "CmdPreviewFormat",   "Format", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "CmdPreview", "s12 w600")
	AddCustomBtn("BtnPrevCopy",   "x715 y475 w95 h34",  "CmdPreviewCopy",     "Copy",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "CmdPreview", "s12 w600")
	AddCustomBtn("BtnPrevClose",  "x820 y475 w95 h34",  "CmdPreviewGuiClose", "Close",  "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "CmdPreview", "s12 w600")

	showOpts := GetWindowShowOpts("CmdPreview", 930, 525)
	Gui, CmdPreview:Show, %showOpts%
	ApplyWindowPos("CmdPreview", "CmdPreview")
	return

CmdPreviewGuiSize:
	If (A_EventInfo = 1)
		return
	editW := A_GuiWidth - 30
	editH := A_GuiHeight - 75
	btnY  := A_GuiHeight - 48
	GuiControl, CmdPreview:Move, V_CmdPreview_Box, % "w" editW " h" editH
	MoveCustomBtn("BtnPrevFormat", 15, btnY)
	MoveCustomBtn("BtnPrevCopy",   A_GuiWidth - 215, btnY)
	MoveCustomBtn("BtnPrevClose",  A_GuiWidth - 110, btnY)
return

; Format / Unformat トグルボタン
CmdPreviewFormat:
	Gui, CmdPreview:Submit, NoHide
	; 一旦1コマンド1行に正規化（複数URLがある場合はURLごとに1行ずつ分かれる）
	singleLines := RegExReplace(V_CmdPreview_Box, "\R+(?!(?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp\b))", " ")
	singleLines := RegExReplace(singleLines, "\R{2,}", "`r`n")
	singleLines := Trim(singleLines, " `r`n")

	If (!IsCmdPreviewFormatted) {
		; --- 1行表示 → 改行整形表示へ切り替え ---
		formattedAll := ""
		Loop, Parse, singleLines, `n, `r
		{
			if (Trim(A_LoopField) = "")
				continue
			formattedItem := FormatCliArgs(A_LoopField)
			formattedItem := RegExReplace(formattedItem, "^((?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp))\s+(""https?://[^""]+"")", "$1`r`n$2")
			formattedAll .= formattedItem . "`r`n`r`n"
		}
		GuiControl, CmdPreview:, V_CmdPreview_Box, % RTrim(formattedAll, "`r`n")
		GuiControl, CmdPreview:, BtnPrevFormat_TXT, Single Line
		IsCmdPreviewFormatted := true
	} Else {
		; --- 改行整形表示 → 1行表示（初期状態）へ戻す ---
		GuiControl, CmdPreview:, V_CmdPreview_Box, %singleLines%
		GuiControl, CmdPreview:, BtnPrevFormat_TXT, Format
		IsCmdPreviewFormatted := false
	}
	PostMessage, 0x00B1, 0, 0,, ahk_id %H_sub_gui%
return

; Copyボタン：表示状態に関わらず1URL＝1行のコマンドに整えてクリップボードにコピー
CmdPreviewCopy:
	Gui, CmdPreview:Submit, NoHide
	copyText := RegExReplace(V_CmdPreview_Box, "\R+(?!(?:""[^""]*yt-dlp(?:\.exe)?""|yt-dlp\b))", " ")
	copyText := RegExReplace(copyText, "\R{2,}", "`r`n")
	Clipboard := Trim(copyText, " `r`n")
	ToolTip,Command copied to clipboard.
	SetTimer, RemovePreviewToolTip, -1500
return

RemovePreviewToolTip:
	ToolTip
return

CmdPreviewGuiClose:
CmdPreviewGuiEscape:
	SaveWindowPos("CmdPreview", "CmdPreview")
	CleanupGuiButtons("CmdPreview")
	Gui, 1:-Disabled
	Gui, CmdPreview:Destroy
	Gui, 1:Show
return
}

; ==============================================================================
; ComboBoxのドロップダウン展開中に Delete キーで選択中の履歴を個別削除する処理
; ==============================================================================
WM_KEYDOWN(wParam, lParam, msg, hwnd) {
    global HistoryCombos, Opt_Deduplicate
    static VK_RETURN          := 0x0D
         , VK_DELETE          := 0x2E
         , VK_F2              := 0x71
         , VK_F5              := 0x74
         , VK_A               := 0x41
         , VK_V               := 0x56
         , CB_GETDROPPEDSTATE := 0x0157

    ; --- Edit / ListView 共通の Ctrl+A 全選択（メイン・サブGUI互換対策） ---
    if (wParam = VK_A && GetKeyState("Ctrl", "P") && !GetKeyState("Alt", "P") && !GetKeyState("Shift", "P")) {
        WinGetClass, ctrlClass, ahk_id %hwnd%
        if (ctrlClass = "Edit") {
            PostMessage, 0x00B1, 0, -1,, ahk_id %hwnd% ; EM_SETSEL (全選択)
            return 0
        } else if (ctrlClass = "SysListView32") {
            Gui, DlHistory:+LastFoundExist
            if (WinExist() && WinActive("ahk_id " WinExist())) {
                Gui, DlHistory:Default
                Gui, DlHistory:ListView, V_HistLV
                LV_Modify(0, "Select")
                UpdateHistoryActionBtns()
                return 0
            }
        }
    }

    ; --- メイン画面アクティブ時のショートカット（Ctrl+Shift+V / Ctrl+Shift+C） ---
    if (GetKeyState("Ctrl", "P") && GetKeyState("Shift", "P") && !GetKeyState("Alt", "P")) {
        Gui, 1:+LastFoundExist
        hMainGui := WinExist()
        if (hMainGui && WinActive("ahk_id " hMainGui) && DllCall("IsWindowEnabled", "Ptr", hMainGui)) {
            if (wParam = VK_V) {
                SetTimer, OnCtrlShiftVInvertPaste, -1
                return 0
            } else if (wParam = 0x43) { ; VK_C = 0x43
                SetTimer, OnPreview, -1
                return 0
            }
        }
    }

    ; --- V_Edit でのショートカット（Ctrl+V / Ctrl+Enter） ---
    if (GetKeyState("Ctrl", "P") && !GetKeyState("Alt", "P") && !GetKeyState("Shift", "P")) {
        GuiControlGet, focusedVar, 1:FocusV
        if (focusedVar = "V_Edit") {
            if (wParam = VK_V) {
                SetTimer, OnCtrlVUnifiedPaste, -1
                return 0
            } else if (wParam = VK_RETURN) {
                if (Fu_extract_URL() != "") {
                    SetTimer, OnDownload, -1
                }
                return 0
            }
        }
    }

    ; ---設定ウィンドウの ListView 上での Enter / F2 操作 ---
    if (wParam = VK_RETURN || wParam = VK_F2) {
        WinGetClass, ctrlClass, ahk_id %hwnd%
        if (ctrlClass = "SysListView32") {
            ; 1. Site-Specific Filename Rules (SiteRules)
            Gui, SiteRules:+LastFoundExist
            if (WinExist() && WinActive("ahk_id " WinExist())) {
                if (wParam = VK_RETURN) {
                    SetTimer, RuleLoadToEdit, -1
                    return 0
                }
                ; SiteRulesには個別Renameダイアログが無いため、編集欄へロードしてPattern欄にフォーカス
                if (wParam = VK_F2) {
                    SetTimer, RuleFocusPatternEdit, -1
                    return 0
                }
            }

            ; 2. aria2c Excluded Sites (Aria2Ex)
            Gui, Aria2Ex:+LastFoundExist
            if (WinExist() && WinActive("ahk_id " WinExist())) {
                if (wParam = VK_RETURN) {
                    SetTimer, Aria2LoadToEdit, -1
                    return 0
                }
                if (wParam = VK_F2) {
                    SetTimer, Aria2FocusPatternEdit, -1
                    return 0
                }
            }

            ; 3. Sort Priority (-S) Order & Presets (SortOrder)
            Gui, SortOrder:+LastFoundExist
            if (WinExist() && WinActive("ahk_id " WinExist())) {
                GuiControlGet, focusedLv, SortOrder:FocusV
                if (focusedLv = "V_PresetLV") {
                    if (wParam = VK_RETURN) {
                        SetTimer, PresetApplyPreview, -1
                        return 0
                    } else if (wParam = VK_F2) {
                        SetTimer, PresetRename, -1
                        return 0
                    }
                }
            }

            ; 4. Manage Format / Extra Options Presets (ManageTxtPresets)
            Gui, ManageTxtPresets:+LastFoundExist
            if (WinExist() && WinActive("ahk_id " WinExist())) {
                if (wParam = VK_RETURN) {
                    SetTimer, TxtPresetLoadToEdit, -1
                    return 0
                } else if (wParam = VK_F2) {
                    SetTimer, TxtPresetRename, -1
                    return 0
                }
            }
        }
    }

    ; --- Download History の ListView 上での Delete キー個別削除 ---
    if (wParam = VK_DELETE) {
        Gui, DlHistory:+LastFoundExist
        if (WinExist() && WinActive("ahk_id " WinExist())) {
            WinGetClass, ctrlClass, ahk_id %hwnd%
            if (ctrlClass = "SysListView32") {
                SetTimer, HistoryDeleteSelected, -1
                return 0
            }
        }
    }

    ; --- Download History の F5 リロード ---
    if (wParam = VK_F5) {
        Gui, DlHistory:+LastFoundExist
        if (WinExist() && WinActive("ahk_id " WinExist())) {
            SetTimer, HistoryReloadFromFile, -1
            return 0
        }
    }

    ; --- 以下、既存の ComboBox 用 Delete キー処理 ---
    if (wParam != VK_DELETE)
        return

    GuiControlGet, focusedVar, 1:FocusV
    if (focusedVar = "")
        return

    isHistoryCombo := false
    For index, comboVar in HistoryCombos {
        if (comboVar = focusedVar) {
            isHistoryCombo := true
            break
        }
    }
    if (!isHistoryCombo)
        return

    GuiControlGet, hCombo, 1:Hwnd, %focusedVar%
    SendMessage, %CB_GETDROPPEDSTATE%, 0, 0,, ahk_id %hCombo%
    if (ErrorLevel = 1) {
        fn := Func("DeleteSelectedComboItem").Bind(hCombo)
        SetTimer, %fn%, -1
        return 0
    }
}

OnCtrlVUnifiedPaste:
    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    VarSetCapacity(selStart, 4, 0), VarSetCapacity(selEnd, 4, 0)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B0, "Ptr", &selStart, "Ptr", &selEnd) ; EM_GETSEL
    sPos := NumGet(selStart, 0, "UInt")
    ePos := NumGet(selEnd, 0, "UInt")

    ; テキストがドラッグ選択されている場合は、部分編集として選択範囲のみ置換
    if (sPos != ePos) {
If RegExMatch(Clipboard, "^[\s　]*$") {
    SetPasteFeedback("(Clipboard is empty)", , true)
    return
}
        clipClean := RegExReplace(Clipboard, "\R", "`r`n")
        DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00C2, "Ptr", 1, "Str", clipClean)
        SetPasteFeedback("(Replaced selection)")
        return
    }

    ; 未選択時は Paste ボタンと全く同じ処理（OnPaste）を実行
    Gosub, OnPaste
    GuiControlGet, newTxt, 1:, V_Edit
    endPos := StrLen(newTxt)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", endPos, "Ptr", endPos)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B7, "Ptr", 0, "Ptr", 0)
return

OnCtrlShiftVInvertPaste:
    origAppend := Opt_Append
    Opt_Append := Opt_Append ? 0 : 1
    Gosub, OnPaste
    Opt_Append := origAppend
    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    GuiControlGet, newTxt, 1:, V_Edit
    endPos := StrLen(newTxt)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", endPos, "Ptr", endPos)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B7, "Ptr", 0, "Ptr", 0)
return

; ==============================================================================
; URL入力欄（Edit）の右クリック「貼り付け」を共通貼り付け処理に統合するフック
; ==============================================================================
global pUrlEditPasteCb := 0

HookUrlEditPaste(hEdit) {
    global pUrlEditPasteCb
    if (!hEdit)
        return
    if (!pUrlEditPasteCb)
        pUrlEditPasteCb := RegisterCallback("UrlEditPasteProc", "Fast")
    DllCall("comctl32\SetWindowSubclass", "Ptr", hEdit, "Ptr", pUrlEditPasteCb, "Ptr", hEdit, "Ptr", 0)
}

UrlEditPasteProc(hWnd, uMsg, wParam, lParam, uIdSubclass, dwRefData) {
    global pUrlEditPasteCb
    static WM_PASTE := 0x0302, WM_NCDESTROY := 0x0082
    if (uMsg = WM_PASTE) {
        ; OS標準の貼り付けをキャンセルし、Ctrl+Vと全く同じ統合処理を実行
        SetTimer, OnCtrlVUnifiedPaste, -1
        return 0
    } else if (uMsg = WM_NCDESTROY) {
        ; ★登録時と同じポインタを渡して確実に解除する
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hWnd, "Ptr", pUrlEditPasteCb, "Ptr", uIdSubclass)
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hWnd, "UInt", uMsg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

; ==============================================================================
; ブラウザからのリンク・テキスト D&D（OLE IDropTarget）受け入れ処理
; ==============================================================================
RegisterUrlEditOleDrop(hEdit) {
    static vTbl := 0, pDropTarget := 0
    if (!hEdit)
        return

    DllCall("shell32\DragAcceptFiles", "Ptr", hEdit, "Int", 1)

    if (!vTbl) {
        is64 := (A_PtrSize = 8)
        VarSetCapacity(vTbl, 7 * A_PtrSize, 0)
        NumPut(RegisterCallback("OleDT_QueryInterface", "Fast", 3),              vTbl, 0 * A_PtrSize, "Ptr")
        NumPut(RegisterCallback("OleDT_AddRef",         "Fast", 1),              vTbl, 1 * A_PtrSize, "Ptr")
        NumPut(RegisterCallback("OleDT_Release",        "Fast", 1),              vTbl, 2 * A_PtrSize, "Ptr")
        NumPut(RegisterCallback("OleDT_DragEnter",      "Fast", is64 ? 5 : 6),   vTbl, 3 * A_PtrSize, "Ptr")
        NumPut(RegisterCallback("OleDT_DragOver",       "Fast", is64 ? 4 : 5),   vTbl, 4 * A_PtrSize, "Ptr")
        NumPut(RegisterCallback("OleDT_DragLeave",      "Fast", 1),              vTbl, 5 * A_PtrSize, "Ptr")
        NumPut(RegisterCallback("OleDT_Drop",           "Fast", is64 ? 5 : 6),   vTbl, 6 * A_PtrSize, "Ptr")

        VarSetCapacity(pDropTarget, A_PtrSize, 0)
        NumPut(&vTbl, pDropTarget, 0, "Ptr")
    }

    DllCall("ole32\OleInitialize", "Ptr", 0)
    DllCall("ole32\RevokeDragDrop", "Ptr", hEdit)
    DllCall("ole32\RegisterDragDrop", "Ptr", hEdit, "Ptr", &pDropTarget)
}

OleDT_QueryInterface(this, riid, ppvObject) {
    NumPut(this, ppvObject + 0, 0, "Ptr")
    return 0 ; S_OK
}
OleDT_AddRef(this) {
    return 1
}
OleDT_Release(this) {
    return 1
}
OleDT_DragEnter(this, pDataObj, grfKeyState, args*) {
    pdwEffect := args[args.MaxIndex()]
    NumPut(5, pdwEffect + 0, 0, "UInt") ; DROPEFFECT_COPY (1) | DROPEFFECT_LINK (4)
    return 0
}
OleDT_DragOver(this, grfKeyState, args*) {
    pdwEffect := args[args.MaxIndex()]
    NumPut(5, pdwEffect + 0, 0, "UInt") ; DROPEFFECT_COPY (1) | DROPEFFECT_LINK (4)
    return 0
}
OleDT_DragLeave(this) {
    return 0
}

OleDT_Drop(this, pDataObj, grfKeyState, args*) {
    global DroppedOleText, DroppedOleFiles, DroppedOleInvert
    pdwEffect := args[args.MaxIndex()]
    NumPut(5, pdwEffect + 0, 0, "UInt") ; DROPEFFECT_COPY (1) | DROPEFFECT_LINK (4)

    ; grfKeyState: MK_SHIFT (0x04) かつ MK_CONTROL (0x08) が押されていればモード反転フラグを立てる
    DroppedOleInvert := ((grfKeyState & 0x0C) = 0x0C) || (GetKeyState("Ctrl", "P") && GetKeyState("Shift", "P"))

    vtbl := NumGet(pDataObj + 0, 0, "Ptr")
    pGetData := NumGet(vtbl + 0, 3 * A_PtrSize, "Ptr") ; IDataObject::GetData

    ; 1. Firefox / Chrome / Edge のリンクURL専用フォーマットを優先取得
    urlTxt := OleDT_ExtractBrowserUrl(pDataObj, pGetData)
    if (urlTxt != "") {
        DroppedOleText := urlTxt
        SetTimer, OnOleTextDropped, -1
        return 0
    }

    ; 2. 通常の選択テキスト（CF_UNICODETEXT = 13 / CF_TEXT = 1）を取得
    txt := OleDT_ExtractUnicodeText(pDataObj, pGetData)
    if (txt != "") {
        DroppedOleText := txt
        SetTimer, OnOleTextDropped, -1
        return 0
    }

    ; 3. エクスプローラーからのファイル/フォルダドロップ（CF_HDROP = 15）
    files := OleDT_ExtractHDropFiles(pDataObj, pGetData)
    if (files != "") {
        DroppedOleFiles := files
        SetTimer, OnOleFilesDropped, -1
        return 0
    }

    return 0
}

; Firefox / Vivaldi / Chrome / Microsoft Edge の各種D&D形式からURLを抽出
OleDT_ExtractBrowserUrl(pDataObj, pGetData) {
    static cfMozUrl := DllCall("RegisterClipboardFormatW", "WStr", "text/x-moz-url", "UInt")
         , cfUrlW   := DllCall("RegisterClipboardFormatW", "WStr", "UniformResourceLocatorW", "UInt")
         , cfUrlA   := DllCall("RegisterClipboardFormatW", "WStr", "UniformResourceLocator", "UInt")
         , cfHtml   := DllCall("RegisterClipboardFormatW", "WStr", "HTML Format", "UInt")
         , cfFileContents := DllCall("RegisterClipboardFormatW", "WStr", "FileContents", "UInt")

    ; 1) Firefox / Vivaldi の "text/x-moz-url"（1行目がURL、2行目がタイトル）
    rawMoz := OleDT_GetHGlobalText(pDataObj, pGetData, cfMozUrl, "UTF-16")
    if (rawMoz != "") {
        Loop, Parse, rawMoz, `n, `r
        {
            line := Trim(A_LoopField)
            if (line != "")
                return line
        }
    }

    ; 2) Windows標準の "UniformResourceLocatorW" / "UniformResourceLocator"
    rawUrlW := OleDT_GetHGlobalText(pDataObj, pGetData, cfUrlW, "UTF-16")
    if (Trim(rawUrlW) != "")
        return Trim(rawUrlW)

    rawUrlA := OleDT_GetHGlobalText(pDataObj, pGetData, cfUrlA, "CP0")
    if (Trim(rawUrlA) != "")
        return Trim(rawUrlA)

    ; 3) Microsoft Edge の仮想 .url ファイル形式（FileContents の中身から URL= を抽出）
    rawFile := OleDT_GetVirtualFileText(pDataObj, pGetData, cfFileContents)
    if (rawFile != "") {
        if RegExMatch(rawFile, "im)^URL=(https?://[^\r\n]+)", m)
            return Trim(m1)
    }

    ; 4) Microsoft Edge の "HTML Format"（<a href="..."> からリンク先URLを抽出）
    rawHtml := OleDT_GetHGlobalText(pDataObj, pGetData, cfHtml, "UTF-8")
    if (rawHtml != "") {
        if RegExMatch(rawHtml, "i)<a\b[^>]*?\bhref\s*=\s*[""'](https?://[^""']+)[""']", m)
            return Trim(m1)
    }

    return ""
}

; Edge が仮想 .url ファイルとして渡す FileContents（HGLOBAL / IStream 両対応）の読み取り
OleDT_GetVirtualFileText(pDataObj, pGetData, cfFormat) {
    if (!cfFormat)
        return ""
    fmtSize := (A_PtrSize = 8) ? 32 : 20
    VarSetCapacity(fmt, fmtSize, 0)
    NumPut(cfFormat, fmt, 0, "UShort")
    NumPut(1,        fmt, (A_PtrSize = 8) ? 16 : 8,  "UInt") ; DVASPECT_CONTENT
    NumPut(0,        fmt, (A_PtrSize = 8) ? 20 : 12, "Int")  ; lindex = 0 (1番目の仮想ファイル)
    NumPut(5,        fmt, (A_PtrSize = 8) ? 24 : 16, "UInt") ; TYMED_HGLOBAL(1) | TYMED_ISTREAM(4)

    stgSize := 3 * A_PtrSize
    VarSetCapacity(stg, stgSize, 0)

    hr := DllCall(pGetData, "Ptr", pDataObj, "Ptr", &fmt, "Ptr", &stg, "Int")
    if (hr != 0)
        return ""

    tymed := NumGet(stg, 0, "UInt")
    ptr   := NumGet(stg, A_PtrSize, "Ptr")
    txt   := ""

    if (tymed = 1 && ptr) { ; TYMED_HGLOBAL
        pMem := DllCall("GlobalLock", "Ptr", ptr, "Ptr")
        if (pMem) {
            sz := DllCall("GlobalSize", "Ptr", ptr, "UPtr")
            txt := (NumGet(pMem + 0, 0, "UShort") = 0xFEFF)
                 ? StrGet(pMem + 2, (sz // 2) - 1, "UTF-16")
                 : StrGet(pMem, sz, "UTF-8")
            DllCall("GlobalUnlock", "Ptr", ptr)
        }
    } else if (tymed = 4 && ptr) { ; TYMED_ISTREAM
        stVtbl := NumGet(ptr + 0, 0, "Ptr")
        pRead  := NumGet(stVtbl + 0, 3 * A_PtrSize, "Ptr") ; IStream::Read
        VarSetCapacity(buf, 4096, 0)
        bytesRead := 0
        if (DllCall(pRead, "Ptr", ptr, "Ptr", &buf, "UInt", 4094, "UInt*", bytesRead, "Int") = 0 && bytesRead > 0) {
            txt := (NumGet(buf, 0, "UShort") = 0xFEFF)
                 ? StrGet(&buf + 2, (bytesRead // 2) - 1, "UTF-16")
                 : StrGet(&buf, bytesRead, "UTF-8")
        }
    }
    DllCall("ole32\ReleaseStgMedium", "Ptr", &stg)
    return txt
}

OleDT_ExtractUnicodeText(pDataObj, pGetData) {
    txt := OleDT_GetHGlobalText(pDataObj, pGetData, 13, "UTF-16") ; CF_UNICODETEXT
    if (txt != "")
        return txt
    return OleDT_GetHGlobalText(pDataObj, pGetData, 1, "CP0")      ; CF_TEXT
}

OleDT_GetHGlobalText(pDataObj, pGetData, cfFormat, encoding) {
    if (!cfFormat)
        return ""
    fmtSize := (A_PtrSize = 8) ? 32 : 20
    VarSetCapacity(fmt, fmtSize, 0)
    NumPut(cfFormat, fmt, 0, "UShort")
    NumPut(1,        fmt, (A_PtrSize = 8) ? 16 : 8,  "UInt") ; DVASPECT_CONTENT
    NumPut(-1,       fmt, (A_PtrSize = 8) ? 20 : 12, "Int")  ; lindex = -1
    NumPut(1,        fmt, (A_PtrSize = 8) ? 24 : 16, "UInt") ; TYMED_HGLOBAL

    stgSize := 3 * A_PtrSize
    VarSetCapacity(stg, stgSize, 0)

    hr := DllCall(pGetData, "Ptr", pDataObj, "Ptr", &fmt, "Ptr", &stg, "Int")
    if (hr != 0)
        return ""

    hGlobal := NumGet(stg, A_PtrSize, "Ptr")
    pMem := DllCall("GlobalLock", "Ptr", hGlobal, "Ptr")
    txt := ""
    if (pMem) {
        txt := StrGet(pMem, encoding)
        DllCall("GlobalUnlock", "Ptr", hGlobal)
    }
    DllCall("ole32\ReleaseStgMedium", "Ptr", &stg)
    return txt
}

OleDT_ExtractHDropFiles(pDataObj, pGetData) {
    ; FORMATETC: cfFormat=15 (CF_HDROP), dwAspect=1, lindex=-1, tymed=1 (TYMED_HGLOBAL)
    fmtSize := (A_PtrSize = 8) ? 32 : 20
    VarSetCapacity(fmt, fmtSize, 0)
    NumPut(15, fmt, 0, "UShort")
    NumPut(1,  fmt, (A_PtrSize = 8) ? 16 : 8,  "UInt")
    NumPut(-1, fmt, (A_PtrSize = 8) ? 20 : 12, "Int")
    NumPut(1,  fmt, (A_PtrSize = 8) ? 24 : 16, "UInt")

    stgSize := 3 * A_PtrSize
    VarSetCapacity(stg, stgSize, 0)

    hr := DllCall(pGetData, "Ptr", pDataObj, "Ptr", &fmt, "Ptr", &stg, "Int")
    if (hr != 0)
        return ""

    hDrop := NumGet(stg, A_PtrSize, "Ptr")
    count := DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", 0xFFFFFFFF, "Ptr", 0, "UInt", 0)
    out := ""
    Loop, %count% {
        idx := A_Index - 1
        len := DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", idx, "Ptr", 0, "UInt", 0)
        VarSetCapacity(buf, (len + 1) * 2, 0)
        DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", idx, "Str", buf, "UInt", len + 1)
        out .= (out = "" ? "" : "`n") . buf
    }
    DllCall("ole32\ReleaseStgMedium", "Ptr", &stg)
    return out
}

OnOleTextDropped:
    origAppend := Opt_Append
    if (DroppedOleInvert)
        Opt_Append := Opt_Append ? 0 : 1
    ApplyInputUrlsText(DroppedOleText, "(Dropped text is empty)", "(No valid URLs in dropped link)")
    Opt_Append := origAppend
    DroppedOleText := ""
    DroppedOleInvert := false
    GuiControlGet, hMainEdit, 1:Hwnd, V_Edit
    GuiControlGet, newTxt, 1:, V_Edit
    endPos := StrLen(newTxt)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B1, "Ptr", endPos, "Ptr", endPos)
    DllCall("SendMessage", "Ptr", hMainEdit, "UInt", 0x00B7, "Ptr", 0, "Ptr", 0)
return

OnOleFilesDropped:
    origAppend := Opt_Append
    if (DroppedOleInvert)
        Opt_Append := Opt_Append ? 0 : 1
    ProcessDroppedFilesToEdit(DroppedOleFiles)
    Opt_Append := origAppend
    DroppedOleFiles := ""
    DroppedOleInvert := false
return

ProcessDroppedFilesToEdit(fileList) {
    CombinedText := ""
    Loop, Parse, fileList, `n, `r
    {
        DroppedItem := A_LoopField
        If (DroppedItem = "" || !FileExist(DroppedItem))
            continue

        FileGetAttrib, attr, %DroppedItem%
        If InStr(attr, "D") {
            Loop, Files, %DroppedItem%\*.*, FR
            {
                If A_LoopFileExt in txt,url,lnk,csv,md,log
                {
                    extracted := ReadDroppedFileContent(A_LoopFileFullPath)
                    If (extracted != "") {
                        If (CombinedText != "")
                            CombinedText .= "`r`n"
                        CombinedText .= extracted
                    }
                }
            }
        } Else {
            extracted := ReadDroppedFileContent(DroppedItem)
            If (extracted != "") {
                If (CombinedText != "")
                    CombinedText .= "`r`n"
                CombinedText .= extracted
            }
        }
    }
    ApplyInputUrlsText(CombinedText, "(Dropped item is empty)", "(No valid URLs in dropped item)")
}


DeleteSelectedComboItem(hCombo) {
    static CB_GETCURSEL     := 0x0147
         , CB_DELETESTRING  := 0x0144
         , CB_GETCOUNT      := 0x0146
         , CB_SETCURSEL     := 0x014E
         , CB_SHOWDROPDOWN  := 0x014F

    ; 現在リスト上でハイライト（選択）されているインデックスを取得
    SendMessage, %CB_GETCURSEL%, 0, 0,, ahk_id %hCombo%
    idx := ErrorLevel
    if (idx = 0xFFFFFFFF || idx < 0)
        return

    ; 選択されていた項目をリストから削除
    SendMessage, %CB_DELETESTRING%, %idx%, 0,, ahk_id %hCombo%

    ; 削除後の残り項目数を確認し、次の項目にカーソルを合わせる
    SendMessage, %CB_GETCOUNT%, 0, 0,, ahk_id %hCombo%
    count := ErrorLevel
    if (count > 0) {
        newIdx := (idx >= count) ? (count - 1) : idx
        SendMessage, %CB_SETCURSEL%, %newIdx%, 0,, ahk_id %hCombo%
        ; 削除時にリストが閉じる挙動を防ぎ、連続削除しやすくする
        SendMessage, %CB_SHOWDROPDOWN%, 1, 0,, ahk_id %hCombo%
    } else {
        ; 全件削除された場合は入力欄もクリアしてリストを閉じる
        ControlSetText, , , ahk_id %hCombo%
        SendMessage, %CB_SHOWDROPDOWN%, 0, 0,, ahk_id %hCombo%
    }
UpdateAllComboClearBtns() ; 
}

; ==============================================================================
; 汎用ダークテーマ独自ツールチップ登録関数
; 引数:
;   targetHwnd : ホバー対象コントロールのHWND
;   title      : 見出しテキスト
;   content    : 文字列 または [{label: "項目名", desc: "説明文"}, ...] の配列
;   w, h       : ポップアップの幅・高さ
;   posMode    : 表示位置 ("TopRight" / "TopLeft" / "BottomRight" / "BottomLeft")
; ==============================================================================
RegisterCustomTooltip(targetHwnd, title, content, w := 350, h := 100, posMode := "TopRight", delay := 600, ownerGui := "1") {
    global CustomTooltips
    static tipCounter := 0

    tipCounter++
    guiName := "CustomTip_" tipCounter
    borderColor := "80889F"
    bgColor     := "272C3A"

    w := S_Val(w)
    h := S_Val(h)

    ;+Owner%ownerGui% にする
    Gui, %guiName%:New, +Owner%ownerGui% -Caption +AlwaysOnTop +ToolWindow +E0x08000000
    Gui, %guiName%:Color, %bgColor%
    Gui, %guiName%:Margin, 0, 0

    ; 1pxのカスタム枠線
    Gui, %guiName%:Add, Progress, % "x0 y0 w" w " h1 Background" borderColor
    Gui, %guiName%:Add, Progress, % "x0 y" (h - 1) " w" w " h1 Background" borderColor
    Gui, %guiName%:Add, Progress, % "x0 y0 w1 h" h " Background" borderColor
    Gui, %guiName%:Add, Progress, % "x" (w - 1) " y0 w1 h" h " Background" borderColor

    ; 見出し
    Gui, %guiName%:Font, % S_Font("s11 bold cA5E7A5"), Segoe UI
    Gui, %guiName%:Add, Text, % "x" S_Val(14) " y" S_Val(10) " BackgroundTrans", %title%

    curY := S_Val(38)
    if (IsObject(content)) {
        ; 配列形式（項目名 + 説明文）の描画
        For idx, item in content {
            labelText := "• " item.label " :"
            Gui, %guiName%:Font, % S_Font("s10 bold cE8F3FD"), Segoe UI
            Gui, %guiName%:Add, Text, % "x" S_Val(16) " y" curY " BackgroundTrans hwndhLbl", %labelText%
            GuiControlGet, lblPos, %guiName%:Pos, %hLbl%

            descX := lblPosX + lblPosW + S_Val(6)
            descW := w - descX - S_Val(14)
            Gui, %guiName%:Font, % S_Font("s10 normal cE9EEF4"), Segoe UI
            Gui, %guiName%:Add, Text, % "x" descX " y" curY " w" descW " BackgroundTrans hwndhDesc", % item.desc
            GuiControlGet, descPos, %guiName%:Pos, %hDesc%

            curY += Max(lblPosH, descPosH) + S_Val(6)
        }
    } else {
        ; 単一文字列の描画
        Gui, %guiName%:Font, % S_Font("s10 normal cE9EEF4"), Segoe UI
        Gui, %guiName%:Add, Text, % "x" S_Val(16) " y" curY " w" (w - S_Val(32)) " BackgroundTrans", %content%
    }

    CustomTooltips[targetHwnd] := { GuiName: guiName, OwnerGui: ownerGui, W: w, H: h, PosMode: posMode, Delay: delay }
    Gui, 1:Default
} ; ← この閉じカッコが抜けていました

;btn.GuiName を自動的に ownerGui として渡す
RegisterBtnTooltip(btnName, title, content, w := 350, h := 97, posMode := "TopRight", delay := 600) {
    global CustomButtons
    btn := CustomButtons[btnName]
    if (IsObject(btn))
        RegisterCustomTooltip(btn.hTxt, title, content, w, h, posMode, delay, btn.GuiName)
}

;サブGUIを閉じるときに該当GUIのツールチップを一括破棄する関数
CleanupGuiTooltips(ownerGui) {
    global CustomTooltips, PendingTipHwnd, ActiveTipHwnd
    SetTimer, OnShowDelayedTooltip, Off
    PendingTipHwnd := 0
    ActiveTipHwnd := 0

    toDelete := []
    For hwnd, tipObj in CustomTooltips {
        if (IsObject(tipObj) && tipObj.OwnerGui = ownerGui) {
            Gui, % tipObj.GuiName ":Destroy"
            toDelete.Push(hwnd)
        }
    }
    For _, hwnd in toDelete
        CustomTooltips.Delete(hwnd)
}

ShowCustomTooltip(targetHwnd) {
    global CustomTooltips, hUrlCount, ActiveTipHwnd
    tip := CustomTooltips[targetHwnd]
    if (!IsObject(tip))
        return

    ; 1. 親ウィンドウが非アクティブ、またはサブGUI表示中で無効化(+Disabled)されている場合は表示しない
    Gui, % tip.OwnerGui ":+LastFoundExist"
    hOwner := WinExist()
    if (!hOwner || !WinActive("ahk_id " hOwner) || !DllCall("IsWindowEnabled", "Ptr", hOwner))
        return

    ; 2. クリック中またはすでにマウスが離れている場合は中止
    if (GetKeyState("LButton", "P") || GetKeyState("RButton", "P"))
        return
    MouseGetPos,,,, ctrlCheck, 2
    if (ctrlCheck != targetHwnd)
        return
    ; ドロップダウンリスト展開中（CB_GETDROPPEDSTATE = 0x0157）は表示しない
    SendMessage, 0x0157, 0, 0,, ahk_id %targetHwnd%
    if (ErrorLevel = 1)
        return

    ; 3. 動的ビルドが必要な場合（Rule Matches）は既存GUIを破棄してから再構築
    if (targetHwnd = hUrlCount) {
        Gui, % tip.GuiName ":Destroy"
        if (!BuildUrlMatchTooltip(tip))
            return

        ; ビルド中にマウスが外れた・クリックされた・親ウィンドウが非アクティブになった場合は表示せず破棄
        MouseGetPos,,,, ctrlAfterBuild, 2
        if (ctrlAfterBuild != targetHwnd || GetKeyState("LButton", "P") || GetKeyState("RButton", "P") || !WinActive("ahk_id " hOwner)) {
            Gui, % tip.GuiName ":Destroy"
            return
        }
    }

    CoordMode, Mouse, Screen
    MouseGetPos, mx, my
    offset := S_Val(12)

    if (tip.PosMode = "TopLeft") {
        showX := mx - tip.W - offset
        showY := my - tip.H - offset
    } else if (tip.PosMode = "BottomRight") {
        showX := mx + offset
        showY := my + offset
    } else if (tip.PosMode = "BottomLeft") {
        showX := mx - tip.W - offset
        showY := my + offset
    } else {
        showX := mx + offset
        showY := my - tip.H - offset
    }

    SysGet, vLeft, 76
    SysGet, vTop, 77
    SysGet, vWidth, 78
    SysGet, vHeight, 79
    if (showX < vLeft + 5)
        showX := vLeft + 5
    if (showX + tip.W > vLeft + vWidth - 5)
        showX := vLeft + vWidth - tip.W - 5
    if (showY < vTop + 5)
        showY := vTop + 5
    if (showY + tip.H > vTop + vHeight - 5)
        showY := vTop + vHeight - tip.H - 5

    ActiveTipHwnd := targetHwnd
    Gui, % tip.GuiName ":Show", % "x" showX " y" showY " NoActivate"
    SetTimer, WatchActiveTooltip, 100
}

HideCustomTooltip(targetHwnd) {
    global CustomTooltips
    SetTimer, WatchActiveTooltip, Off
    tip := CustomTooltips[targetHwnd]
    if (IsObject(tip))
        Gui, % tip.GuiName ":Hide"
}

; 表示中・待機中の全ツールチップを強制終了してリセットする関数
HideAllCustomTooltips() {
    global CustomTooltips, PendingTipHwnd, ActiveTipHwnd, SuppressTipHwnd, LastTipHideTick
    SetTimer, OnShowDelayedTooltip, Off
    SetTimer, WatchActiveTooltip, Off
    PendingTipHwnd := 0
    SuppressTipHwnd := 0
    LastTipHideTick := 0
    if (ActiveTipHwnd) {
        HideCustomTooltip(ActiveTipHwnd)
        ActiveTipHwnd := 0
    }
    For _, tipObj in CustomTooltips {
        if (IsObject(tipObj)) {
            try Gui, % tipObj.GuiName ":Hide"
        }
    }
}

; ウィンドウが非アクティブになったらツールチップと待機タイマーを即座にリセット
WM_ACTIVATE(wParam, lParam, msg, hwnd) {
    global PendingTipHwnd, ActiveTipHwnd, SuppressTipHwnd, LastTipHideTick
    if ((wParam & 0xFFFF) = 0) { ; WA_INACTIVE (0)
        SetTimer, OnShowDelayedTooltip, Off
        SetTimer, WatchActiveTooltip, Off
        PendingTipHwnd := 0
        SuppressTipHwnd := 0
        LastTipHideTick := 0 ;別ウィンドウ切り替え後は連続ホバー判定をリセット
        if (ActiveTipHwnd) {
            HideCustomTooltip(ActiveTipHwnd)
            ActiveTipHwnd := 0
        }
    }
}

; 表示中のツールチップを定期監視し、取りこぼしを防ぐ
WatchActiveTooltip:
    if (!ActiveTipHwnd) {
        SetTimer, WatchActiveTooltip, Off
        return
    }

    tip := CustomTooltips[ActiveTipHwnd]
    if (!IsObject(tip)) {
        ActiveTipHwnd := 0
        SetTimer, WatchActiveTooltip, Off
        return
    }

    ; 1. 親ウィンドウが非アクティブになった場合
    Gui, % tip.OwnerGui ":+LastFoundExist"
    hOwner := WinExist()
    if (!hOwner || !WinActive("ahk_id " hOwner)) {
        HideCustomTooltip(ActiveTipHwnd)
        ActiveTipHwnd := 0
        LastTipHideTick := A_TickCount
        return
    }

    ; 2. マウスボタン（左/右/中）が押下された場合
    if (GetKeyState("LButton", "P") || GetKeyState("RButton", "P") || GetKeyState("MButton", "P")) {
        SuppressTipHwnd := ActiveTipHwnd
        HideCustomTooltip(ActiveTipHwnd)
        ActiveTipHwnd := 0
        return
    }

    ; 3. カーソルが対象コントロールから外れた場合（WM_MOUSELEAVE取りこぼし対策）
    MouseGetPos,,,, ctrlUnderMouse, 2
    if (ctrlUnderMouse != ActiveTipHwnd) {
        HideCustomTooltip(ActiveTipHwnd)
        ActiveTipHwnd := 0
        LastTipHideTick := A_TickCount
        return
    }
return

ShowSiteRulesWindow() {
    global
    ; メイン画面(GUI 1)からURL一覧を取得し、ComboBox用の改行区切り文字列を作る
    urlList := Fu_extract_URL()
    comboItems := ""
    if (urlList != "") {
        Loop, Parse, urlList, `n, `r
        {
            u := Trim(A_LoopField)
            if (u != "")
                comboItems .= (comboItems = "" ? "" : "`n") . u
        }
    }

    HideAllCustomTooltips()
    Gui, 1:+Disabled
    CurrentEditRow := 0
    Gui, SiteRules:New, +Owner1 +Resize +MinSize650x420 +LabelSiteRulesGui +Delimiter`n, Site-Specific Filename Rules
    Gui, SiteRules:Color, 414756, 272C3A
    Gui, SiteRules:Font, s11 cE9EEF4, Segoe UI

    ; ルール一覧 (ListView)
    Gui, SiteRules:Add, ListView, vV_RulesLV hwndhRulesLV gOnRuleSelect x15 y15 w820 h200 Checked -Multi AltSubmit NoSort Background434958 cF3F8FE, Active`nURL Pattern (RegEx)`nFilename Template`nNote
    RegisterZebraListView(hRulesLV)
    LoadListViewColWidths("SiteRules", "V_RulesLV", "SiteRules", [55, 260, 290, 190])

    For idx, r in SiteRulesList {
        chk := r.Enabled ? "Check" : ""
        LV_Add(chk, "", r.Pattern, r.Template, r.Note)
    }

    ; 編集フォーム（2 : 3 : 1 の比率：w267 / w400 / w133）
    Gui, SiteRules:Font, s10 bold cE8F3FD
    Gui, SiteRules:Add, Text, vLbl_RulePat x15 y230, URL Pattern (RegEx) - Double-click a row to edit:
    Gui, SiteRules:Add, Text, vLbl_RuleTpl x292 y230, Output Template (use {LIMIT} for Title Limit):
    Gui, SiteRules:Add, Text, vLbl_RuleNte x702 y230, Note:

    Gui, SiteRules:Font, s11 normal cF3F8FE
    Gui, SiteRules:Add, Edit, vV_RulePattern gOnRuleTestUpdate x15 y252 w267 h26
    Gui, SiteRules:Add, Edit, vV_RuleTemplate gOnRuleTestUpdate x292 y252 w400 h26
    Gui, SiteRules:Add, Edit, vV_RuleNote x702 y252 w133 h26

    ; 操作ボタン（Insert Tag ▾ も Output Template 右端に揃える: 702 - 110 = 592）
    AddCustomBtn("BtnRuleAdd",    "x15 y288 w70 h28",  "RuleAdd",       "Add",          "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s11 w600")
    AddCustomBtn("BtnRuleUpdate", "x93 y288 w80 h28",  "RuleUpdate",    "Update",       "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s11 w600")
    AddCustomBtn("BtnRuleDel",    "x181 y288 w75 h28", "RuleDelete",    "Delete",       "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s11 w600")
    AddCustomBtn("BtnRuleUp",     "x268 y288 w38 h28", "RuleMoveUp",    "↑",            "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s11 w600")
    AddCustomBtn("BtnRuleDown",   "x311 y288 w38 h28", "RuleMoveDown",  "↓",            "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s11 w600")
    AddCustomBtn("BtnRuleTags",   "x592 y288 w105 h28","RuleInsertTag", "Insert Tag ▾", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s11 w600")

    ; 初期状態は行未選択のため Update と Delete を無効化
    SetCustomBtnEnable("BtnRuleUpdate", 0)
    SetCustomBtnEnable("BtnRuleDel", 0)

    ; ★RegEx テストエリア（ComboBox化：プルダウン選択＋手入力の両対応）
    Gui, SiteRules:Font, s10 bold cE8F3FD
    Gui, SiteRules:Add, Text, vLbl_RuleTestUrl x15 y330, Test URL:
    Gui, SiteRules:Font, s11 normal cF3F8FE
    Gui, SiteRules:Add, ComboBox, vV_RuleTestUrl hwndhCb_RuleTest gOnRuleTestUpdate x85 y325 w750, %comboItems%
    if (comboItems != "")
        GuiControl, SiteRules:Choose, V_RuleTestUrl, 1
    SetComboCueBanner(hCb_RuleTest, "Select a URL from main window or paste a sample URL to test...")

    Gui, SiteRules:Font, s9 bold cA5E7A5
    Gui, SiteRules:Add, Text, vLbl_RuleTestStatus x15 y358 w820 h20,
    Gui, SiteRules:Font, s9 normal cE9EEF4
    Gui, SiteRules:Add, Text, vLbl_RuleTestPreview x15 y378 w820 h20,

    ; 下部 Save / Cancel ボタン
    AddCustomBtn("BtnRuleSave",   "x635 y408 w95 h34",  "RuleSaveAll",     "Save",         "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s12 w600")
    AddCustomBtn("BtnRuleCancel", "x740 y408 w95 h34",  "SiteRulesGuiClose","Cancel",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SiteRules", "s12 w600")

    showOpts := GetWindowShowOpts("SiteRules", 850, 458)
    Gui, SiteRules:Show, %showOpts%
    ApplyWindowPos("SiteRules", "SiteRules")
    return

; リアルタイムテスト更新サブルーチン
OnRuleTestUpdate:
    Gui, SiteRules:Submit, NoHide
    Gui, 1:Submit, NoHide

    testUrl := Trim(V_RuleTestUrl)
    pat     := V_RulePattern
    tpl     := V_RuleTemplate

    if (testUrl = "") {
        Gui, SiteRules:Font, s9 bold c9BA5B0
        GuiControl, SiteRules:Font, Lbl_RuleTestStatus
        GuiControl, SiteRules:, Lbl_RuleTestStatus, Status: Enter a Test URL above to verify your RegEx pattern.
        GuiControl, SiteRules:, Lbl_RuleTestPreview,
        return
    }

    if (pat = "") {
        Gui, SiteRules:Font, s9 bold c9BA5B0
        GuiControl, SiteRules:Font, Lbl_RuleTestStatus
        GuiControl, SiteRules:, Lbl_RuleTestStatus, Status: URL pattern is empty.
        GuiControl, SiteRules:, Lbl_RuleTestPreview,
        return
    }

    ; RegExマッチング実行（構文エラー時は ErrorLevel にエラー内容が入る）
    foundPos := RegExMatch(testUrl, "i)" . pat, m)
    if (ErrorLevel != 0) {
        Gui, SiteRules:Font, s9 bold cFF8080
        GuiControl, SiteRules:Font, Lbl_RuleTestStatus
        GuiControl, SiteRules:, Lbl_RuleTestStatus, % "✕ RegEx Syntax Error: " ErrorLevel
        GuiControl, SiteRules:, Lbl_RuleTestPreview,
        return
    }

    if (!foundPos) {
        Gui, SiteRules:Font, s9 bold cFF8080
        GuiControl, SiteRules:Font, Lbl_RuleTestStatus
        GuiControl, SiteRules:, Lbl_RuleTestStatus, ✕ No Match
        GuiControl, SiteRules:, Lbl_RuleTestPreview,
        return
    }

    ; キャプチャグループ {REGEX_1}～{REGEX_9} の抽出表示とプレビュー展開
    groupsInfo := ""
    previewTpl := (tpl != "") ? tpl : "%(title).{LIMIT}s%(id& [{}]|)s"
    Loop, 9 {
        val := m%A_Index%
        if (val != "")
            groupsInfo .= "  |  {REGEX_" A_Index "} = """ val """"
        previewTpl := StrReplace(previewTpl, "{REGEX_" A_Index "}", val)
    }

    ; {IF_AFFIX}, {LIMIT}, {PREFIX}, {SUFFIX} の簡易プレビュー展開
    pfx := Fu_SanitizeFilenamePart(V_prefix)
    sfx := Fu_SanitizeFilenamePart(V_suffix)
    hasAffix := (pfx != "" || sfx != "")
    while RegExMatch(previewTpl, "s)\{IF_AFFIX:(.*?);;(.*?)\}", am) {
        chosen := hasAffix ? am1 : am2
        previewTpl := StrReplace(previewTpl, am, chosen,, 1)
    }
    if (V_title_limit != "") {
        previewTpl := StrReplace(previewTpl, "{LIMIT}", V_title_limit)
    } else {
        previewTpl := StrReplace(previewTpl, ".{LIMIT}", "")
        previewTpl := StrReplace(previewTpl, "{LIMIT}", "")
    }

    if InStr(previewTpl, "{PREFIX}")
        previewTpl := StrReplace(previewTpl, "{PREFIX}", pfx)
    else
        previewTpl := pfx . previewTpl

    if (SubStr(previewTpl, -6) != ".%(ext)s") {
        if InStr(previewTpl, "{SUFFIX}")
            previewTpl := StrReplace(previewTpl, "{SUFFIX}", sfx) . ".%(ext)s"
        else
            previewTpl .= sfx . ".%(ext)s"
    } else {
        bodyPart := SubStr(previewTpl, 1, StrLen(previewTpl) - 7)
        if InStr(bodyPart, "{SUFFIX}")
            bodyPart := StrReplace(bodyPart, "{SUFFIX}", sfx)
        else
            bodyPart .= sfx
        previewTpl := bodyPart . ".%(ext)s"
    }

    Gui, SiteRules:Font, s9 bold cA5E7A5
    GuiControl, SiteRules:Font, Lbl_RuleTestStatus
    GuiControl, SiteRules:, Lbl_RuleTestStatus, % "✓ Matched! (Pos: " foundPos ")" groupsInfo
    GuiControl, SiteRules:, Lbl_RuleTestPreview, % "Output Template Preview:  " previewTpl
return

; ウィンドウリサイズ時のレイアウト調整
SiteRulesGuiSize:
    If (A_EventInfo = 1)
        return

    lvW := A_GuiWidth - 30
    lvH := A_GuiHeight - 258
    GuiControl, SiteRules:Move, V_RulesLV, % "w" lvW " h" lvH

    lblY      := A_GuiHeight - 228
    editY     := A_GuiHeight - 206
    subBtnY   := A_GuiHeight - 170
    testUrlY  := A_GuiHeight - 131
    testStatY := A_GuiHeight - 100
    testPrevY := A_GuiHeight - 80
    mainBtnY  := A_GuiHeight - 50

    ; 3つの入力欄の合計利用可能幅（ウィンドウ幅 - 左右余白30 - 欄同士の隙間20）
    availEditW := A_GuiWidth - 50
    ; 2 : 3 : 1 の比率で比例配分
    patW  := Round(availEditW * (2 / 6))
    tplW  := Round(availEditW * (3 / 6))
    noteW := availEditW - patW - tplW

    tplX  := 15 + patW + 10
    noteX := tplX + tplW + 10

    GuiControl, SiteRules:MoveDraw, Lbl_RulePat, % "x15 y" lblY " w" patW
    GuiControl, SiteRules:MoveDraw, Lbl_RuleTpl, % "x" tplX " y" lblY " w" tplW
    GuiControl, SiteRules:MoveDraw, Lbl_RuleNte, % "x" noteX " y" lblY " w" noteW

    GuiControl, SiteRules:MoveDraw, V_RulePattern,  % "x15 y" editY " w" patW
    GuiControl, SiteRules:MoveDraw, V_RuleTemplate, % "x" tplX " y" editY " w" tplW
    GuiControl, SiteRules:MoveDraw, V_RuleNote,     % "x" noteX " y" editY " w" noteW

    MoveCustomBtn("BtnRuleAdd",    15,  subBtnY)
    MoveCustomBtn("BtnRuleUpdate", 93,  subBtnY)
    MoveCustomBtn("BtnRuleDel",    181, subBtnY)
    MoveCustomBtn("BtnRuleUp",     268, subBtnY)
    MoveCustomBtn("BtnRuleDown",   311, subBtnY)
    MoveCustomBtn("BtnRuleTags",   noteX - 110, subBtnY)

    GuiControl, SiteRules:MoveDraw, Lbl_RuleTestUrl,     % "y" (testUrlY + 3)
    GuiControl, SiteRules:MoveDraw, V_RuleTestUrl,       % "y" testUrlY " w" (A_GuiWidth - 100)
    GuiControl, SiteRules:MoveDraw, Lbl_RuleTestStatus,  % "y" testStatY " w" lvW
    GuiControl, SiteRules:MoveDraw, Lbl_RuleTestPreview, % "y" testPrevY " w" lvW

    MoveCustomBtn("BtnRuleSave",   A_GuiWidth - 215, mainBtnY)
    MoveCustomBtn("BtnRuleCancel", A_GuiWidth - 110, mainBtnY)
return

OnRuleSelect:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    row := LV_GetNext(0)

    if (A_GuiEvent = "Normal" || (A_GuiEvent = "I" && InStr(ErrorLevel, "S", true))) {
        SetCustomBtnEnable("BtnRuleDel", (row > 0))
    }

    if (A_GuiEvent = "DoubleClick" && row > 0) {
        Gosub, RuleLoadToEdit
    }
return

;選択行を下部の編集欄に反映する共通処理
RuleLoadToEdit:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    row := LV_GetNext(0)
    if (row > 0) {
        CurrentEditRow := row
        LV_GetText(pat, row, 2)
        LV_GetText(tpl, row, 3)
        LV_GetText(nte, row, 4)
        GuiControl, SiteRules:, V_RulePattern, %pat%
        GuiControl, SiteRules:, V_RuleTemplate, %tpl%
        GuiControl, SiteRules:, V_RuleNote, %nte%
        SetCustomBtnEnable("BtnRuleUpdate", 1)
        Gosub, OnRuleTestUpdate
    }
return

;F2押下時に編集欄へ反映しつつURL Pattern入力欄へフォーカス
RuleFocusPatternEdit:
    Gosub, RuleLoadToEdit
    GuiControl, SiteRules:Focus, V_RulePattern
    GuiControlGet, hEd, SiteRules:Hwnd, V_RulePattern
    PostMessage, 0x00B1, 0, -1,, ahk_id %hEd%
return

; Addボタン：常に新しい行として末尾に追加し、その行を選択状態にする
RuleAdd:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    Gui, SiteRules:Submit, NoHide
    if (Trim(V_RulePattern) = "" || Trim(V_RuleTemplate) = "")
        return

    newRow := LV_Add("Check Select Focus", "", V_RulePattern, V_RuleTemplate, V_RuleNote)
    LV_Modify(newRow, "Vis")
    CurrentEditRow := newRow
    SetCustomBtnEnable("BtnRuleUpdate", 1)
    SetCustomBtnEnable("BtnRuleDel", 1)
return

; Updateボタン：選択中の行を上書き更新する
RuleUpdate:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    Gui, SiteRules:Submit, NoHide
    if (Trim(V_RulePattern) = "" || Trim(V_RuleTemplate) = "")
        return

    if (CurrentEditRow > 0 && CurrentEditRow <= LV_GetCount()) {
        LV_Modify(CurrentEditRow, "", "", V_RulePattern, V_RuleTemplate, V_RuleNote)
    }
return

; Deleteボタン：選択行を削除し、次の行にフォーカスを移して連続削除可能にする
RuleDelete:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    selRow := LV_GetNext(0)
    if (selRow > 0) {
        LV_Delete(selRow)
        if (CurrentEditRow = selRow) {
            CurrentEditRow := 0
            GuiControl, SiteRules:, V_RulePattern,
            GuiControl, SiteRules:, V_RuleTemplate,
            GuiControl, SiteRules:, V_RuleNote,
            SetCustomBtnEnable("BtnRuleUpdate", 0)
        } else if (CurrentEditRow > selRow) {
            CurrentEditRow--
        }

        ;削除後の残り行数に応じて、同じ位置（末尾なら1つ前）の行を再選択
        cnt := LV_GetCount()
        if (cnt > 0) {
            nextRow := (selRow > cnt) ? cnt : selRow
            LV_Modify(nextRow, "Select Focus Vis")
            SetCustomBtnEnable("BtnRuleDel", 1)
        } else {
            SetCustomBtnEnable("BtnRuleDel", 0)
        }
        Gosub, OnRuleTestUpdate
    }
return

RuleInsertTag:
    try Menu, RuleTagMenu, DeleteAll
    try Menu, RegexSubMenu, DeleteAll

    ; --- サブメニュー: 正規表現グループ (1～5) ---
    Menu, RegexSubMenu, Add, Group 1 : {REGEX_1}, OnSelectRuleTag
    Menu, RegexSubMenu, Add, Group 2 : {REGEX_2}, OnSelectRuleTag
    Menu, RegexSubMenu, Add, Group 3 : {REGEX_3}, OnSelectRuleTag
    Menu, RegexSubMenu, Add, Group 4 : {REGEX_4}, OnSelectRuleTag
    Menu, RegexSubMenu, Add, Group 5 : {REGEX_5}, OnSelectRuleTag

    ; --- 1. 基本メタデータ ---
    Menu, RuleTagMenu, Add, Title : `%(title).{LIMIT}s,            OnSelectRuleTag
    Menu, RuleTagMenu, Add, Video ID : `%(id)s,                   OnSelectRuleTag
    Menu, RuleTagMenu, Add, Uploader : `%(uploader)s,             OnSelectRuleTag
    Menu, RuleTagMenu, Add, Uploader ID : `%(uploader_id)s,       OnSelectRuleTag
    Menu, RuleTagMenu, Add, Site Name : `%(extractor_key)s,       OnSelectRuleTag
    Menu, RuleTagMenu, Add

    ; --- 2. 投稿日時 ---
    Menu, RuleTagMenu, Add, Date (YYYY-MM-DD) : `%(upload_date>`%Y-`%m-`%d)s, OnSelectRuleTag
    Menu, RuleTagMenu, Add, Date (YYYYMMDD) : `%(upload_date)s,   OnSelectRuleTag
    Menu, RuleTagMenu, Add

    ; --- 3. 画質・フォーマット ---
    Menu, RuleTagMenu, Add, Resolution : `%(resolution)s,         OnSelectRuleTag
    Menu, RuleTagMenu, Add, FPS : `%(fps)sfps,                    OnSelectRuleTag
    Menu, RuleTagMenu, Add, Dynamic Range : `%(dynamic_range)s,   OnSelectRuleTag
    Menu, RuleTagMenu, Add, Format ID : `%(format_id)s,           OnSelectRuleTag
    Menu, RuleTagMenu, Add, Extension : .`%(ext)s,                OnSelectRuleTag
    Menu, RuleTagMenu, Add

    ; --- 4. カスタム制御・正規表現 ---
    Menu, RuleTagMenu, Add, RegEx Match 1 : {REGEX_1},             OnSelectRuleTag
    Menu, RuleTagMenu, Add, More RegEx Groups,                     :RegexSubMenu
    Menu, RuleTagMenu, Add, Prefix Pos : {PREFIX},                 OnSelectRuleTag
    Menu, RuleTagMenu, Add, Suffix Pos : {SUFFIX},                 OnSelectRuleTag
    Menu, RuleTagMenu, Add, Affix Branch : {IF_AFFIX:with_affix;;no_affix}, OnSelectRuleTag

    ShowPopupMenuUnderCtrl("SiteRules", "BtnRuleTags_TXT", "RuleTagMenu")
    Gosub, OnRuleTestUpdate
return

OnSelectRuleTag:
    tagText := RegExReplace(A_ThisMenuItem, "^.+? : ", "")
    Control, EditPaste, %tagText%, Edit2, Site-Specific Filename Rules
return

RuleMoveUp:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    selRow := LV_GetNext(0)
    if (selRow <= 1)
        return
    SwapListViewRows(selRow, selRow - 1)
    if (CurrentEditRow = selRow)
        CurrentEditRow := selRow - 1
    else if (CurrentEditRow = selRow - 1)
        CurrentEditRow := selRow
return

RuleMoveDown:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    selRow := LV_GetNext(0)
    if (selRow = 0 || selRow >= LV_GetCount())
        return
    SwapListViewRows(selRow, selRow + 1)
    if (CurrentEditRow = selRow)
        CurrentEditRow := selRow + 1
    else if (CurrentEditRow = selRow + 1)
        CurrentEditRow := selRow
return

RuleSaveAll:
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV
    SiteRulesList := []
    Loop % LV_GetCount() {
        isChecked := (LV_GetNext(A_Index - 1, "C") = A_Index) ? 1 : 0
        LV_GetText(pat, A_Index, 2)
        LV_GetText(tpl, A_Index, 3)
        LV_GetText(nte, A_Index, 4)
        SiteRulesList.Push({Enabled: isChecked, Pattern: pat, Template: tpl, Note: nte})
    }
    Gosub, SaveSiteRulesToIni
    Gosub, SiteRulesGuiClose
    Gosub, CheckURLs ; 
return


SiteRulesGuiClose:
SiteRulesGuiEscape:
    SaveListViewColWidths(hRulesLV, "SiteRules", 4)
    UnregisterZebraListView(hRulesLV)
    SaveWindowPos("SiteRules", "SiteRules")
    CleanupGuiButtons("SiteRules")
    Gui, 1:-Disabled
    Gui, SiteRules:Destroy
    Gui, 1:Show
return
}


SaveSiteRulesToIni:
    sep := Chr(31)
    IniDelete, %IniFile%, SiteRules
    For idx, r in SiteRulesList {
        line := r.Enabled . sep . r.Pattern . sep . r.Template . sep . r.Note
        IniWrite, %line%, %IniFile%, SiteRules, Rule%idx%
    }
return

LoadSiteRulesFromIni:
    SiteRulesList := []
    sep := Chr(31)
    Loop {
        IniRead, line, %IniFile%, SiteRules, Rule%A_Index%, ERROR
        if (line = "ERROR")
            break
        parts := StrSplit(line, sep)
        SiteRulesList.Push({Enabled: parts[1], Pattern: parts[2], Template: parts[3], Note: parts[4]})
    }
return

SwapListViewRows(row1, row2) {
    Gui, SiteRules:Default
    Gui, SiteRules:ListView, V_RulesLV

    ; row1 の情報を取得
    chk1 := (LV_GetNext(row1 - 1, "C") = row1) ? "Check" : "-Check"
    LV_GetText(pat1, row1, 2)
    LV_GetText(tpl1, row1, 3)
    LV_GetText(nte1, row1, 4)

    ; row2 の情報を取得
    chk2 := (LV_GetNext(row2 - 1, "C") = row2) ? "Check" : "-Check"
    LV_GetText(pat2, row2, 2)
    LV_GetText(tpl2, row2, 3)
    LV_GetText(nte2, row2, 4)

    ; 内容を交換して選択状態にする
    LV_Modify(row1, chk2 . " -Select", "", pat2, tpl2, nte2)
    LV_Modify(row2, chk1 . " Select Focus", "", pat1, tpl1, nte1)
}

; ==============================================================================
; aria2c 除外サイト設定ウィンドウ（↑↓並び替え・Test URL判定機能付き）
; ==============================================================================
ShowAria2ExcludeWindow() {
    global
    ; メイン画面(GUI 1)からURL一覧を取得
    urlList := Fu_extract_URL()
    comboItems := ""
    if (urlList != "") {
        Loop, Parse, urlList, `n, `r
        {
            u := Trim(A_LoopField)
            if (u != "")
                comboItems .= (comboItems = "" ? "" : "`n") . u
        }
    }
    
    HideAllCustomTooltips()
    Gui, 1:+Disabled
    CurrentAria2EditRow := 0
    Gui, Aria2Ex:New, +Owner1 +Resize +MinSize540x410 +LabelAria2ExGui +Delimiter`n, aria2c Excluded Sites (Auto Mode)
    Gui, Aria2Ex:Color, 414756, 272C3A
    Gui, Aria2Ex:Font, s11 cE9EEF4, Segoe UI

    ; 除外リスト (ListView) ※初期ウィンドウ幅 640 に合わせて w610 に拡張
    Gui, Aria2Ex:Add, ListView, vV_Aria2LV hwndhAria2LV gOnAria2Select x15 y15 w610 h190 Checked -Multi AltSubmit NoSort Background434958 cF3F8FE, Active`nURL Pattern (RegEx)`nNote
    RegisterZebraListView(hAria2LV)
    LoadListViewColWidths("Aria2Ex", "V_Aria2LV", "Aria2Ex", [55, 315, 220])

    For idx, item in Aria2ExcludeList {
        chk := item.Enabled ? "Check" : ""
        LV_Add(chk, "", item.Pattern, item.Note)
    }

    ; 編集フォーム（URL Pattern w360 : Note w240 ＝ 1.5 : 1、Noteは固定幅）
    Gui, Aria2Ex:Font, s10 bold cE8F3FD
    Gui, Aria2Ex:Add, Text, vLbl_Aria2Pat x15 y220, URL Pattern (RegEx) - Double-click a row to edit:
    Gui, Aria2Ex:Add, Text, vLbl_Aria2Nte x385 y220, Note:

    Gui, Aria2Ex:Font, s11 normal cF3F8FE
    Gui, Aria2Ex:Add, Edit, vV_Aria2Pattern gOnAria2TestUpdate x15 y242 w360 h26
    Gui, Aria2Ex:Add, Edit, vV_Aria2Note x385 y242 w240 h26

    ; 操作ボタン（Add / Update / Delete / ↑ / ↓）
    Gui, Aria2Ex:Font, bold s11,Segoe UI
    AddCustomBtn("BtnAria2Add",    "x15 y278 w70 h28",  "Aria2Add",      "Add",    "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s11 w600")
    AddCustomBtn("BtnAria2Update", "x93 y278 w80 h28",  "Aria2Update",   "Update", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s11 w600")
    AddCustomBtn("BtnAria2Del",    "x181 y278 w75 h28", "Aria2Delete",   "Delete", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s11 w600")
    AddCustomBtn("BtnAria2Up",     "x268 y278 w38 h28", "Aria2MoveUp",   "↑",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s11 w600")
    AddCustomBtn("BtnAria2Down",   "x311 y278 w38 h28", "Aria2MoveDown", "↓",      "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s11 w600")

    SetCustomBtnEnable("BtnAria2Update", 0)
    SetCustomBtnEnable("BtnAria2Del", 0)

    ; ★RegEx テストエリア（ComboBox幅もウィンドウ幅 640 に合わせて w540 に拡張）
    Gui, Aria2Ex:Font, s10 bold cE8F3FD
    Gui, Aria2Ex:Add, Text, vLbl_Aria2TestUrl x15 y320, Test URL:
    Gui, Aria2Ex:Font, s11 normal cF3F8FE
    Gui, Aria2Ex:Add, ComboBox, vV_Aria2TestUrl hwndhCb_Aria2Test gOnAria2TestUpdate x85 y315 w540, %comboItems%
    if (comboItems != "")
        GuiControl, Aria2Ex:Choose, V_Aria2TestUrl, 1
    SetComboCueBanner(hCb_Aria2Test, "Select a URL from main window or paste a sample URL to test...")

    Gui, Aria2Ex:Font, s9 bold cA5E7A5
    Gui, Aria2Ex:Add, Text, vLbl_Aria2TestStatus x15 y348 w610 h20,

    ; 保存 / キャンセルボタン（右端揃え: 640 - 215 = 425 / 640 - 110 = 530）
    Gui, Aria2Ex:Font, bold s13
    AddCustomBtn("BtnAria2Save",   "x425 y380 w95 h34",  "Aria2SaveAll",    "Save",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s12 w600")
    AddCustomBtn("BtnAria2Cancel", "x530 y380 w95 h34",  "Aria2ExGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "Aria2Ex", "s12 w600")

    showOpts := GetWindowShowOpts("Aria2Ex", 640, 430)
    Gui, Aria2Ex:Show, %showOpts%
    ApplyWindowPos("Aria2Ex", "Aria2Ex")
    Gosub, OnAria2TestUpdate
    return


; リアルタイム除外判定テスト更新
OnAria2TestUpdate:
    Gui, Aria2Ex:Submit, NoHide
    testUrl := Trim(V_Aria2TestUrl)
    pat     := V_Aria2Pattern

    if (testUrl = "") {
        Gui, Aria2Ex:Font, s9 bold c9BA5B0
        GuiControl, Aria2Ex:Font, Lbl_Aria2TestStatus
        GuiControl, Aria2Ex:, Lbl_Aria2TestStatus, Status: Enter a Test URL above to verify your RegEx pattern.
        return
    }

    if (pat = "") {
        Gui, Aria2Ex:Font, s9 bold c9BA5B0
        GuiControl, Aria2Ex:Font, Lbl_Aria2TestStatus
        GuiControl, Aria2Ex:, Lbl_Aria2TestStatus, Status: URL Pattern is empty.
        return
    }

    foundPos := RegExMatch(testUrl, "i)" . pat)
    if (ErrorLevel != 0) {
        Gui, Aria2Ex:Font, s9 bold cFF8080
        GuiControl, Aria2Ex:Font, Lbl_Aria2TestStatus
        GuiControl, Aria2Ex:, Lbl_Aria2TestStatus, % "✕ RegEx Syntax Error: " ErrorLevel
        return
    }

    if (foundPos) {
        Gui, Aria2Ex:Font, s9 bold cA5E7A5
        GuiControl, Aria2Ex:Font, Lbl_Aria2TestStatus
        GuiControl, Aria2Ex:, Lbl_Aria2TestStatus, % "✓ Excluded (aria2c will NOT be used for this URL)  [Pos: " foundPos "]"
    } else {
        Gui, Aria2Ex:Font, s9 bold cE8F3FD
        GuiControl, Aria2Ex:Font, Lbl_Aria2TestStatus
        GuiControl, Aria2Ex:, Lbl_Aria2TestStatus, • Not Excluded (aria2c WILL be used in Auto mode)
    }
return

; ウィンドウリサイズ時のレイアウト調整
Aria2ExGuiSize:
    If (A_EventInfo = 1)
        return

    lvW := A_GuiWidth - 30
    lvH := A_GuiHeight - 240
    GuiControl, Aria2Ex:Move, V_Aria2LV, % "w" lvW " h" lvH

    lblY      := A_GuiHeight - 210
    editY     := A_GuiHeight - 188
    subBtnY   := A_GuiHeight - 152
    testUrlY  := A_GuiHeight - 110
    testStatY := A_GuiHeight - 80
    mainBtnY  := A_GuiHeight - 50

    noteX := A_GuiWidth - 255
    patW  := noteX - 15 - 10

    GuiControl, Aria2Ex:MoveDraw, Lbl_Aria2Pat, % "y" lblY
    GuiControl, Aria2Ex:MoveDraw, Lbl_Aria2Nte, % "x" noteX " y" lblY

    GuiControl, Aria2Ex:MoveDraw, V_Aria2Pattern, % "y" editY " w" patW
    GuiControl, Aria2Ex:MoveDraw, V_Aria2Note,    % "x" noteX " y" editY " w240"

    MoveCustomBtn("BtnAria2Add",    15,  subBtnY)
    MoveCustomBtn("BtnAria2Update", 93,  subBtnY)
    MoveCustomBtn("BtnAria2Del",    181, subBtnY)
    MoveCustomBtn("BtnAria2Up",     268, subBtnY)
    MoveCustomBtn("BtnAria2Down",   311, subBtnY)

GuiControl, Aria2Ex:MoveDraw, Lbl_Aria2TestUrl,    % "y" (testUrlY + 3)
GuiControl, Aria2Ex:MoveDraw, V_Aria2TestUrl,      % "y" testUrlY " w" (A_GuiWidth - 100)
GuiControl, Aria2Ex:MoveDraw, Lbl_Aria2TestStatus, % "y" testStatY " w" lvW

    MoveCustomBtn("BtnAria2Save",   A_GuiWidth - 215, mainBtnY)
    MoveCustomBtn("BtnAria2Cancel", A_GuiWidth - 110, mainBtnY)
return

OnAria2Select:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    row := LV_GetNext(0)

    if (A_GuiEvent = "Normal" || (A_GuiEvent = "I" && InStr(ErrorLevel, "S", true))) {
        SetCustomBtnEnable("BtnAria2Del", (row > 0))
    }

    if (A_GuiEvent = "DoubleClick" && row > 0) {
        Gosub, Aria2LoadToEdit
    }
return

;選択行を下部の編集欄に反映する共通処理
Aria2LoadToEdit:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    row := LV_GetNext(0)
    if (row > 0) {
        CurrentAria2EditRow := row
        LV_GetText(pat, row, 2)
        LV_GetText(nte, row, 3)
        GuiControl, Aria2Ex:, V_Aria2Pattern, %pat%
        GuiControl, Aria2Ex:, V_Aria2Note, %nte%
        SetCustomBtnEnable("BtnAria2Update", 1)
        Gosub, OnAria2TestUpdate
    }
return

;F2押下時に編集欄へ反映しつつURL Pattern入力欄へフォーカス
Aria2FocusPatternEdit:
    Gosub, Aria2LoadToEdit
    GuiControl, Aria2Ex:Focus, V_Aria2Pattern
    GuiControlGet, hEd, Aria2Ex:Hwnd, V_Aria2Pattern
    PostMessage, 0x00B1, 0, -1,, ahk_id %hEd%
return

Aria2Add:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    Gui, Aria2Ex:Submit, NoHide
    if (Trim(V_Aria2Pattern) = "")
        return

    newRow := LV_Add("Check Select Focus", "", V_Aria2Pattern, V_Aria2Note)
    LV_Modify(newRow, "Vis")
    CurrentAria2EditRow := newRow
    SetCustomBtnEnable("BtnAria2Update", 1)
    SetCustomBtnEnable("BtnAria2Del", 1)
return

Aria2Update:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    Gui, Aria2Ex:Submit, NoHide
    if (Trim(V_Aria2Pattern) = "")
        return

    if (CurrentAria2EditRow > 0 && CurrentAria2EditRow <= LV_GetCount()) {
        LV_Modify(CurrentAria2EditRow, "", "", V_Aria2Pattern, V_Aria2Note)
    }
return

Aria2Delete:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    selRow := LV_GetNext(0)
    if (selRow > 0) {
        LV_Delete(selRow)
        if (CurrentAria2EditRow = selRow) {
            CurrentAria2EditRow := 0
            GuiControl, Aria2Ex:, V_Aria2Pattern,
            GuiControl, Aria2Ex:, V_Aria2Note,
            SetCustomBtnEnable("BtnAria2Update", 0)
        } else if (CurrentAria2EditRow > selRow) {
            CurrentAria2EditRow--
        }

        ;削除後の残り行数に応じて再選択し、連続削除可能にする
        cnt := LV_GetCount()
        if (cnt > 0) {
            nextRow := (selRow > cnt) ? cnt : selRow
            LV_Modify(nextRow, "Select Focus Vis")
            SetCustomBtnEnable("BtnAria2Del", 1)
        } else {
            SetCustomBtnEnable("BtnAria2Del", 0)
        }
        Gosub, OnAria2TestUpdate
    }
return

Aria2MoveUp:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    selRow := LV_GetNext(0)
    if (selRow <= 1)
        return
    SwapAria2Rows(selRow, selRow - 1)
    if (CurrentAria2EditRow = selRow)
        CurrentAria2EditRow := selRow - 1
    else if (CurrentAria2EditRow = selRow - 1)
        CurrentAria2EditRow := selRow
return

Aria2MoveDown:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    selRow := LV_GetNext(0)
    if (selRow = 0 || selRow >= LV_GetCount())
        return
    SwapAria2Rows(selRow, selRow + 1)
    if (CurrentAria2EditRow = selRow)
        CurrentAria2EditRow := selRow + 1
    else if (CurrentAria2EditRow = selRow + 1)
        CurrentAria2EditRow := selRow
return

Aria2SaveAll:
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV
    Aria2ExcludeList := []
    Loop % LV_GetCount() {
        isChecked := (LV_GetNext(A_Index - 1, "C") = A_Index) ? 1 : 0
        LV_GetText(pat, A_Index, 2)
        LV_GetText(nte, A_Index, 3)
        Aria2ExcludeList.Push({Enabled: isChecked, Pattern: pat, Note: nte})
    }
    Gosub, SaveAria2ExcludeToIni
    Gosub, Aria2ExGuiClose
return

Aria2ExGuiClose:
Aria2ExGuiEscape:
    SaveListViewColWidths(hAria2LV, "Aria2Ex", 3)
    UnregisterZebraListView(hAria2LV)
    SaveWindowPos("Aria2Ex", "Aria2Ex")
    CleanupGuiButtons("Aria2Ex")
    Gui, 1:-Disabled
    Gui, Aria2Ex:Destroy
    Gui, 1:Show
return
}

SwapAria2Rows(row1, row2) {
    Gui, Aria2Ex:Default
    Gui, Aria2Ex:ListView, V_Aria2LV

    chk1 := (LV_GetNext(row1 - 1, "C") = row1) ? "Check" : "-Check"
    LV_GetText(pat1, row1, 2)
    LV_GetText(nte1, row1, 3)

    chk2 := (LV_GetNext(row2 - 1, "C") = row2) ? "Check" : "-Check"
    LV_GetText(pat2, row2, 2)
    LV_GetText(nte2, row2, 3)

    LV_Modify(row1, chk2 . " -Select", "", pat2, nte2)
    LV_Modify(row2, chk1 . " Select Focus", "", pat1, nte1)
}

; ==============================================================================
; Sort Priority (-S) 初期プリセット定義関数（初回起動時・復元用）
; ==============================================================================
GetSortOrderPresets() {
    return [ {Name: "1080p MP4 (H.264)",  Order: "lang,vext,aext,vcodec,acodec,res,fps,hdr,vbr,abr,size,proto", Values: "res:~1080p,vcodec:H.264,vext:MP4,acodec:AAC,aext:M4A"}
           , {Name: "720p Compact",       Order: "lang,size,res,vext,aext,vcodec,acodec,fps,hdr,vbr,abr,proto", Values: "res:~720p,vext:MP4,aext:M4A"} ]
}

; ==============================================================================
; Sort Priority (-S) 右の「▼」メニュー表示ハンドラ（親階層フラット表示）
; ==============================================================================
OnEditSortOrder:
    try Menu, SortOrderMenu, DeleteAll

    curOrderStr  := GetCurrentSortOrderStr()
    curValuesStr := GetCurrentSortValuesStr()
    defaultOrder := "lang,res,fps,hdr,vcodec,vbr,acodec,abr,size,proto,vext,aext"

    ; ① プリセット一覧（未登録時は案内を表示）
    if (UserSortPresets.Length() > 0) {
        For idx, up in UserSortPresets {
            Menu, SortOrderMenu, Add, % up.Name, OnSelectUserSortPreset
            if (curOrderStr = up.Order && IsSameSortValues(curValuesStr, up.Values))
                Menu, SortOrderMenu, Check, % up.Name
        }
    } else {
        Menu, SortOrderMenu, Add, (No Presets Saved), CustomBtn_DummyClick
        Menu, SortOrderMenu, Disable, (No Presets Saved)
    }
    Menu, SortOrderMenu, Add

    ; ③ 保存・管理
    Menu, SortOrderMenu, Add, Save Current as Preset...,   OnOpenSaveSortPresetGui
    Menu, SortOrderMenu, Add, Manage Order && Presets...,  OnOpenSortOrderDialog
    if (curValuesStr = "")
        Menu, SortOrderMenu, Disable, Save Current as Preset...
    Menu, SortOrderMenu, Add

    ; ④ クリア・初期化
    Menu, SortOrderMenu, Add, Clear Values (Keep Order),   OnClearSortValues
    if (curValuesStr = "")
        Menu, SortOrderMenu, Disable, Clear Values (Keep Order)

    Menu, SortOrderMenu, Add, Reset Order && Values,       OnResetSortToDefault
    if (curValuesStr = "" && curOrderStr = defaultOrder)
        Menu, SortOrderMenu, Disable, Reset Order && Values

    ShowPopupMenuUnderCtrl("1", "BtnSortOrder_TXT", "SortOrderMenu")
return

; プリセット選択時（並び順 ＋ 保存されている12個のField値を一括適用）
OnSelectUserSortPreset:
    For _, up in UserSortPresets {
        if (up.Name = A_ThisMenuItem) {
            ApplySortOrderFromStr(up.Order)
            ApplySortValuesFromStr(up.Values)
            Gosub, SaveSortOrderToIni
            break
        }
    }
return

OnOpenSaveSortPresetGui:
    ShowSaveSortPresetWindow()
return

OnOpenSortOrderDialog:
    ShowSortOrderWindow()
return

; 12個のDropDownListの値だけをクリア（カスタムした並び順は維持）
OnClearSortValues:
    For _, item in GetDefaultSortOrderList() {
        ctrlVar := (item.Key = "lang") ? "V_alang" : ("V_" . item.Key)
        GuiControl, 1:Choose, %ctrlVar%, 1
    }
return

; 値も並び順もすべて初期状態にリセット
OnResetSortToDefault:
    Gosub, OnClearSortValues
    SortOrderList := GetDefaultSortOrderList()
    Gosub, SaveSortOrderToIni
return

; ==============================================================================
; ダークテーマ カスタムプリセット保存ダイアログ
; ==============================================================================
ShowSaveSortPresetWindow() {
    global
    HideAllCustomTooltips()
    Gui, 1:+Disabled
    Gui, SaveSortPreset:New, +Owner1 +LabelSaveSortPresetGui +Delimiter`n, Save Sort Priority Preset
    Gui, SaveSortPreset:Color, 414756, 272C3A

    Gui, SaveSortPreset:Font, s10 bold cE8F3FD, Segoe UI
    Gui, SaveSortPreset:Add, Text, x15 y14, Preset Name (select existing to overwrite or type new):

    ; 既存プリセット名をプルダウン候補に入れる
    existingNames := ""
    For _, up in UserSortPresets
        existingNames .= (existingNames = "" ? "" : "`n") . up.Name

    Gui, SaveSortPreset:Font, s11 normal cF3F8FE, Segoe UI
    Gui, SaveSortPreset:Add, ComboBox, vV_NewPresetName hwndhCb_PresetName x15 y38 w370, %existingNames%
    SetComboCueBanner(hCb_PresetName, "e.g., 1080p MP4 (H.264) / Lightweight...")

    ; 現在保存される内容のプレビュー表示
    curValPreview := GetCurrentSortValuesStr()
    if (curValPreview = "")
        curValPreview := "(Order only - all field values are empty)"
    Gui, SaveSortPreset:Font, s9 normal c9BA5B0, Segoe UI
    Gui, SaveSortPreset:Add, Text, x15 y74 w370 h34, % "Values: " curValPreview

    AddCustomBtn("BtnSavePresetOk",     "x190 y116 w92 h32", "SaveSortPresetConfirm",  "Save",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SaveSortPreset", "s12 w600")
    AddCustomBtn("BtnSavePresetCancel", "x293 y116 w92 h32", "SaveSortPresetGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SaveSortPreset", "s12 w600")
    Gui, SaveSortPreset:Add, Button, x0 y0 w0 h0 Default Hidden gSaveSortPresetConfirm ;EnterキーでSave実行

    Gui, SaveSortPreset:Show, w400 h162
    GuiControl, SaveSortPreset:Focus, V_NewPresetName
    return

SaveSortPresetConfirm:
    Gui, SaveSortPreset:Submit, NoHide
    pName := Trim(V_NewPresetName)
    if (pName = "") {
        Gui, SaveSortPreset:+OwnDialogs
        MsgBox, 48, Input Required, Please enter a preset name.
        return
    }

    curOrder  := GetCurrentSortOrderStr()
    curValues := GetCurrentSortValuesStr()

    ; 同名プリセットが存在するかチェック
    foundIdx := 0
    For idx, up in UserSortPresets {
        if (up.Name = pName) {
            foundIdx := idx
            break
        }
    }

    if (foundIdx > 0) {
        Gui, SaveSortPreset:+OwnDialogs
        MsgBox, 52, Overwrite Preset, Preset "%pName%" already exists.`nOverwrite it with the current settings?
        IfMsgBox, No
            return
        UserSortPresets[foundIdx] := {Name: pName, Order: curOrder, Values: curValues}
    } else {
        UserSortPresets.Push({Name: pName, Order: curOrder, Values: curValues})
    }

    Gosub, SaveSortOrderToIni
    Gosub, SaveUserSortPresetsToIni
    Gosub, SaveSortPresetGuiClose
return

SaveSortPresetGuiClose:
SaveSortPresetGuiEscape:
    CleanupGuiButtons("SaveSortPreset")
    Gui, 1:-Disabled
    Gui, SaveSortPreset:Destroy
    Gui, 1:Show
return
}

; ==============================================================================
; Sort Priority (-S) 並び替え ＆ カスタムプリセット管理ウィンドウ
; ==============================================================================
ShowSortOrderWindow() {
    global
    HideAllCustomTooltips()
    Gui, 1:+Disabled

    ;すべて空欄だった場合も復元できるようフラグとセットで控える
    HasInitialSortValues := true
    InitialSortValuesStr := GetCurrentSortValuesStr()

    ; ダイアログ内での一時編集用コピーを作成（Cancel時に破棄できるように）
    TempSortPresets := []
    For _, up in UserSortPresets
        TempSortPresets.Push({Name: up.Name, Order: up.Order, Values: up.Values})

    Gui, SortOrder:New, +Owner1 +Resize +MinSize520x604 +LabelSortOrderGui +Delimiter`n, Sort Priority (-S) Order & Presets
    Gui, SortOrder:Color, 414756, 272C3A

    ; --- 上段：Sort Priority 並び替え ---
    Gui, SortOrder:Font, s10 bold cE8F3FD, Segoe UI
    Gui, SortOrder:Add, Text, vLbl_SortDesc x15 y12 w490, Higher items have higher priority in yt-dlp (-S):

    Gui, SortOrder:Font, s11 normal cF3F8FE, Segoe UI
    Gui, SortOrder:Add, ListView, vV_SortLV hwndhSortLV gOnSortOrderSelect x15 y36 w490 h265 -Multi AltSubmit NoSort Background434958 cF3F8FE, Priority`nParameter`nCurrent Value
    RegisterZebraListView(hSortLV)
    LoadListViewColWidths("SortOrder", "V_SortLV", "SortOrder_Order", [60, 200, 205])

    Gui, 1:Submit, NoHide
    For idx, item in SortOrderList {
        varName := (item.Key = "lang") ? "V_alang" : ("V_" . item.Key)
        curVal := %varName%
        if (curVal = "")
            curVal := "(None)"
        LV_Add("", idx, item.Label, curVal)
    }

    AddCustomBtn("BtnSortUp",    "x15 y309 w40 h26",  "SortOrderMoveUp",   "↑",                "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "s11 w600")
    AddCustomBtn("BtnSortDown",  "x61 y309 w40 h26",  "SortOrderMoveDown", "↓",                "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "s11 w600")
    AddCustomBtn("BtnSortReset", "x385 y309 w120 h26","SortOrderReset",    "Restore Defaults", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "w600 s10")

    SetCustomBtnEnable("BtnSortUp", 0)
    SetCustomBtnEnable("BtnSortDown", 0)

    ; --- 下段：Saved Custom Presets (My Presets) 管理 ---
    Gui, SortOrder:Font, s10 bold cA5E7A5, Segoe UI
    Gui, SortOrder:Add, Text, vLbl_PresetDesc x15 y350 w490, Saved Custom Presets (My Presets):

    Gui, SortOrder:Font, s10 normal cF3F8FE, Segoe UI
    Gui, SortOrder:Add, ListView, vV_PresetLV hwndhPresetLV gOnPresetListSelect x15 y372 w490 h130 -Multi AltSubmit NoSort Background434958 cF3F8FE, Preset Name`nSaved Values
    RegisterZebraListView(hPresetLV)
    LoadListViewColWidths("SortOrder", "V_PresetLV", "SortOrder_Presets", [175, 290])

    For _, up in TempSortPresets {
        dispVal := (up.Values != "") ? up.Values : "(Order only)"
        LV_Add("", up.Name, dispVal)
    }

    AddCustomBtn("BtnPresetUp",      "x15 y510 w30 h26",  "PresetMoveUp",          "↑",                "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "s11 w600")
    AddCustomBtn("BtnPresetDown",    "x49 y510 w30 h26",  "PresetMoveDown",        "↓",                "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "s11 w600")
    AddCustomBtn("BtnPresetDel",     "x85 y510 w56 h26",  "PresetDelete",          "Delete",           "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "w600 s9")
    AddCustomBtn("BtnPresetRestore", "x197 y510 w115 h26","PresetRestoreDefaults", "Restore Defaults", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "w600 s9")
    AddCustomBtn("BtnPresetApply",   "x317 y510 w50 h26", "PresetApplyPreview",    "Load",             "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "w600 s9")
    AddCustomBtn("BtnPresetRename",  "x372 y510 w62 h26", "PresetRename",          "Rename",           "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "w600 s9")
    AddCustomBtn("BtnPresetUpdate",  "x439 y510 w66 h26", "PresetOverwrite",       "Update",           "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "w600 s9")

    SetCustomBtnEnable("BtnPresetUp", 0)
    SetCustomBtnEnable("BtnPresetDown", 0)
    SetCustomBtnEnable("BtnPresetApply", 0)
    SetCustomBtnEnable("BtnPresetRename", 0)
    SetCustomBtnEnable("BtnPresetUpdate", 0)
    SetCustomBtnEnable("BtnPresetDel", 0)

    ; --- 最下部：Save / Cancel ---
    AddCustomBtn("BtnSortSave",   "x305 y554 w95 h34", "SortOrderSave",     "Save",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "s12 w600")
    AddCustomBtn("BtnSortCancel", "x410 y554 w95 h34", "SortOrderGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SortOrder", "s12 w600")

    ; 最初のフレームでの描画残像を防ぐため、非表示状態でレイアウト確定させてから表示する
    showOpts := GetWindowShowOpts("SortOrder", 520, 604)
    Gui, SortOrder:Show, %showOpts% Hide
    ApplyWindowPos("SortOrder", "SortOrder")
    Gui, SortOrder:Show
    return
SortOrderGuiSize:
    If (A_EventInfo = 1)
        return

    lvW := A_GuiWidth - 30
    extraH  := A_GuiHeight - 604
    sortLvH := 265 + Round(extraH * 0.6)
    preLvH  := 130 + (extraH - Round(extraH * 0.6))

    sortBtnY := 36 + sortLvH + 8
    preLblY  := sortBtnY + 41
    preLvY   := preLblY + 22
    preBtnY  := preLvY + preLvH + 8
    mainBtnY := A_GuiHeight - 50

    GuiControl, SortOrder:MoveDraw, Lbl_SortDesc,   % "w" lvW
    GuiControl, SortOrder:MoveDraw, V_SortLV,       % "w" lvW " h" sortLvH
    GuiControl, SortOrder:MoveDraw, Lbl_PresetDesc, % "y" preLblY " w" lvW
    GuiControl, SortOrder:MoveDraw, V_PresetLV,     % "y" preLvY " w" lvW " h" preLvH

    ; 上段ボタン
    MoveCustomBtn("BtnSortUp",      15, sortBtnY)
    MoveCustomBtn("BtnSortDown",    61, sortBtnY)
    MoveCustomBtn("BtnSortReset",   A_GuiWidth - 135, sortBtnY)

    ; 下段ボタン（左グループ: ↑ ↓ Delete ／ 右グループ: Restore Defaults Load Rename Update）
    MoveCustomBtn("BtnPresetUp",      15, preBtnY)
    MoveCustomBtn("BtnPresetDown",    49, preBtnY)
    MoveCustomBtn("BtnPresetDel",     85, preBtnY)
    MoveCustomBtn("BtnPresetUpdate",  A_GuiWidth - 81,  preBtnY) ; 幅66 + 右余白15
    MoveCustomBtn("BtnPresetRename",  A_GuiWidth - 148, preBtnY) ; 幅62 + 間隔5
    MoveCustomBtn("BtnPresetApply",   A_GuiWidth - 203, preBtnY) ; 幅50 + 間隔5
    MoveCustomBtn("BtnPresetRestore", A_GuiWidth - 323, preBtnY) ; 幅115 + 間隔5

    ; 最下部 Save / Cancel
    MoveCustomBtn("BtnSortSave",   A_GuiWidth - 215, mainBtnY)
    MoveCustomBtn("BtnSortCancel", A_GuiWidth - 110, mainBtnY)
return

; --- 上段（Sort Order）操作 ---
OnSortOrderSelect:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_SortLV
    row := LV_GetNext(0)
    cnt := LV_GetCount()
    SetCustomBtnEnable("BtnSortUp",   (row > 1))
    SetCustomBtnEnable("BtnSortDown", (row > 0 && row < cnt))
return

SortOrderMoveUp:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_SortLV
    selRow := LV_GetNext(0)
    if (selRow <= 1)
        return
    SwapSortOrderRows(selRow, selRow - 1)
    Gosub, OnSortOrderSelect
return

SortOrderMoveDown:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_SortLV
    selRow := LV_GetNext(0)
    if (selRow = 0 || selRow >= LV_GetCount())
        return
    SwapSortOrderRows(selRow, selRow + 1)
    Gosub, OnSortOrderSelect
return

SortOrderReset:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_SortLV
    LV_Delete()
    Gui, 1:Submit, NoHide
    defaultList := GetDefaultSortOrderList()
    For idx, item in defaultList {
        varName := (item.Key = "lang") ? "V_alang" : ("V_" . item.Key)
        curVal := %varName%
        if (curVal = "")
            curVal := "(None)"
        LV_Add("", idx, item.Label, curVal)
    }
    SetCustomBtnEnable("BtnSortUp", 0)
    SetCustomBtnEnable("BtnSortDown", 0)
return

; --- 下段（My Presets）操作 ---
OnPresetListSelect:
    UpdatePresetListBtns()
    if (A_GuiEvent = "DoubleClick") {
        Gui, SortOrder:Default
        Gui, SortOrder:ListView, V_PresetLV
        if (LV_GetNext(0) > 0)
            Gosub, PresetRename
    }
return

PresetRename:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 0)
        return
    ShowRenameSortPresetWindow(selRow)
return

PresetMoveUp:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 1)
        return
    tmp := TempSortPresets[selRow]
    TempSortPresets[selRow] := TempSortPresets[selRow - 1]
    TempSortPresets[selRow - 1] := tmp
    RefreshPresetListView(selRow - 1)
return

PresetMoveDown:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    selRow := LV_GetNext(0)
    if (selRow = 0 || selRow >= TempSortPresets.Length())
        return
    tmp := TempSortPresets[selRow]
    TempSortPresets[selRow] := TempSortPresets[selRow + 1]
    TempSortPresets[selRow + 1] := tmp
    RefreshPresetListView(selRow + 1)
return

; 選択したプリセットをメイン画面と上段ListViewに即時ロード
PresetApplyPreview:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 0)
        return
    targetPreset := TempSortPresets[selRow]
    ApplySortValuesFromStr(targetPreset.Values)

    ; 上段ListView（Sort Order）もプリセットの並び順と新しい現在値で再描画
    keyToLabel := {}
    For _, item in GetDefaultSortOrderList()
        keyToLabel[item.Key] := item.Label

    Gui, SortOrder:ListView, V_SortLV
    LV_Delete()
    Gui, 1:Submit, NoHide
    Loop, Parse, % targetPreset.Order, `,
    {
        k := Trim(A_LoopField)
        if (!keyToLabel.HasKey(k))
            continue
        varName := (k = "lang") ? "V_alang" : ("V_" . k)
        curVal := %varName%
        if (curVal = "")
            curVal := "(None)"
        LV_Add("", A_Index, keyToLabel[k], curVal)
    }
    SetCustomBtnEnable("BtnSortUp", 0)
    SetCustomBtnEnable("BtnSortDown", 0)
return

; 現在のメイン画面の選択値＋上段ListViewの並び順で選択プリセットを上書き
PresetOverwrite:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 0)
        return

    labelToKey := {}
    For _, item in GetDefaultSortOrderList()
        labelToKey[item.Label] := item.Key

    Gui, SortOrder:ListView, V_SortLV
    lvOrderStr := ""
    Loop % LV_GetCount() {
        LV_GetText(lbl, A_Index, 2)
        lvOrderStr .= (lvOrderStr = "" ? "" : ",") . labelToKey[lbl]
    }

    TempSortPresets[selRow].Order  := lvOrderStr
    TempSortPresets[selRow].Values := GetCurrentSortValuesStr()
    RefreshPresetListView(selRow)
return

PresetDelete:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 0)
        return
    TempSortPresets.RemoveAt(selRow)
    nextSel := (selRow > TempSortPresets.Length()) ? TempSortPresets.Length() : selRow
    RefreshPresetListView(nextSel)
return

PresetRestoreDefaults:
    Gui, SortOrder:+OwnDialogs
    MsgBox, 52, Restore Default Presets, Add default presets to the list?`n(Existing presets with the same name will be skipped.)
    IfMsgBox, No
        return
    existingMap := {}
    For _, up in TempSortPresets
        existingMap[up.Name] := true
    For _, dp in GetSortOrderPresets() {
        if (!existingMap.HasKey(dp.Name))
            TempSortPresets.Push({Name: dp.Name, Order: dp.Order, Values: dp.Values})
    }
    RefreshPresetListView(TempSortPresets.Length())
return

; --- 保存・終了処理 ---
SortOrderSave:
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_SortLV
    labelToKey := {}
    For _, item in GetDefaultSortOrderList()
        labelToKey[item.Label] := item.Key

    newOrder := []
    Loop % LV_GetCount() {
        LV_GetText(lbl, A_Index, 2)
        newOrder.Push({Key: labelToKey[lbl], Label: lbl})
    }
    SortOrderList := newOrder
    UserSortPresets := TempSortPresets

    Gosub, SaveSortOrderToIni
    Gosub, SaveUserSortPresetsToIni
    HasInitialSortValues := false ; Save時は復元しない
    Gosub, SortOrderGuiClose
return

SortOrderGuiClose:
SortOrderGuiEscape:
    if (HasInitialSortValues) {
        ApplySortValuesFromStr(InitialSortValuesStr)
        HasInitialSortValues := false
    }
    SaveListViewColWidths(hSortLV,   "SortOrder_Order",   3)
    SaveListViewColWidths(hPresetLV, "SortOrder_Presets", 2)
    UnregisterZebraListView(hSortLV)
    UnregisterZebraListView(hPresetLV)
    SaveWindowPos("SortOrder", "SortOrder")
    CleanupGuiButtons("SortOrder")
    Gui, 1:-Disabled
    Gui, SortOrder:Destroy
    Gui, 1:Show
return
}

; ==============================================================================
; プリセット名変更（Rename）専用モーダルダイアログ
; ==============================================================================
ShowRenameSortPresetWindow(targetRow) {
    global
    RenameTargetRow := targetRow
    oldName := TempSortPresets[targetRow].Name

    HideAllCustomTooltips()
    Gui, SortOrder:+Disabled
    Gui, RenameSortPreset:New, +OwnerSortOrder +LabelRenameSortPresetGui, Rename Preset
    Gui, RenameSortPreset:Color, 414756, FFFFFF ; ★ コントロール背景色を白(FFFFFF)に変更

    Gui, RenameSortPreset:Font, s10 bold cE8F3FD, Segoe UI
    Gui, RenameSortPreset:Add, Text, x15 y14, New Preset Name:

    Gui, RenameSortPreset:Font, s11 normal c000000, Segoe UI ; ★ 文字色を黒(c000000)に変更
    Gui, RenameSortPreset:Add, Edit, vV_RenamePresetEdit hwndhEd_Rename x15 y38 w350, %oldName%

    AddCustomBtn("BtnRenameOk",     "x170 y78 w92 h32", "RenameSortPresetConfirm",  "OK",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "RenameSortPreset", "s12 w600")
    AddCustomBtn("BtnRenameCancel", "x273 y78 w92 h32", "RenameSortPresetGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "RenameSortPreset", "s12 w600")
    Gui, RenameSortPreset:Add, Button, x0 y0 w0 h0 Default Hidden gRenameSortPresetConfirm

    Gui, RenameSortPreset:Show, w380 h124
    GuiControl, RenameSortPreset:Focus, V_RenamePresetEdit
    PostMessage, 0x00B1, 0, -1,, ahk_id %hEd_Rename% ; IME状態に関係なく確実に全選択
    return

RenameSortPresetConfirm:
    Gui, RenameSortPreset:Submit, NoHide
    newName := Trim(V_RenamePresetEdit)
    if (newName = "") {
        Gui, RenameSortPreset:+OwnDialogs
        MsgBox, 48, Input Required, Please enter a preset name.
        return
    }

    ; 他の行と名前が重複していないかチェック
    For idx, up in TempSortPresets {
        if (idx != RenameTargetRow && up.Name = newName) {
            Gui, RenameSortPreset:+OwnDialogs
            MsgBox, 48, Duplicate Name, Preset "%newName%" already exists.`nPlease choose a different name.
            return
        }
    }

    TempSortPresets[RenameTargetRow].Name := newName
    Gosub, RenameSortPresetGuiClose
    RefreshPresetListView(RenameTargetRow)
return

RenameSortPresetGuiClose:
RenameSortPresetGuiEscape:
    CleanupGuiButtons("RenameSortPreset")
    Gui, SortOrder:-Disabled
    Gui, RenameSortPreset:Destroy
    Gui, SortOrder:Show
return
}

RefreshPresetListView(selectRow := 0) {
    global TempSortPresets
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    LV_Delete()
    For idx, up in TempSortPresets {
        dispVal := (up.Values != "") ? up.Values : "(Order only)"
        opt := (idx = selectRow) ? "Select Focus Vis" : ""
        LV_Add(opt, up.Name, dispVal)
    }
    UpdatePresetListBtns()
}

UpdatePresetListBtns() {
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_PresetLV
    row := LV_GetNext(0)
    cnt := LV_GetCount()
    SetCustomBtnEnable("BtnPresetUp",     (row > 1))
    SetCustomBtnEnable("BtnPresetDown",   (row > 0 && row < cnt))
    SetCustomBtnEnable("BtnPresetApply",  (row > 0))
    SetCustomBtnEnable("BtnPresetRename", (row > 0))
    SetCustomBtnEnable("BtnPresetUpdate", (row > 0))
    SetCustomBtnEnable("BtnPresetDel",    (row > 0))
}

SwapSortOrderRows(row1, row2) {
    Gui, SortOrder:Default
    Gui, SortOrder:ListView, V_SortLV

    LV_GetText(lbl1, row1, 2)
    LV_GetText(val1, row1, 3)
    LV_GetText(lbl2, row2, 2)
    LV_GetText(val2, row2, 3)

    LV_Modify(row1, "-Select", row1, lbl2, val2)
    LV_Modify(row2, "Select Focus", row2, lbl1, val1)
}

GetDefaultSortOrderList() {
    return [ {Key: "lang",   Label: "A-Lang (lang)"}
           , {Key: "res",    Label: "Resolution (res)"}
           , {Key: "fps",    Label: "FPS (fps)"}
           , {Key: "hdr",    Label: "HDR (hdr)"}
           , {Key: "vcodec", Label: "V-Codec (vcodec)"}
           , {Key: "vbr",    Label: "V-Bitrate (vbr)"}
           , {Key: "acodec", Label: "A-Codec (acodec)"}
           , {Key: "abr",    Label: "A-Bitrate (abr)"}
           , {Key: "size",   Label: "File Size (size)"}
           , {Key: "proto",  Label: "Protocol (proto)"}
           , {Key: "vext",   Label: "V-Ext (vext)"}
           , {Key: "aext",   Label: "A-Ext (aext)"} ]
}

SaveSortOrderToIni:
    orderStr := ""
    For _, item in SortOrderList
        orderStr .= item.Key . ","
    orderStr := RTrim(orderStr, ",")
    IniWrite, %orderStr%, %IniFile%, SortPriority, Order
return

LoadSortOrderFromIni:
    defaultList := GetDefaultSortOrderList()
    keyToLabel := {}
    For _, item in defaultList
        keyToLabel[item.Key] := item.Label

    IniRead, orderStr, %IniFile%, SortPriority, Order, ERROR
    SortOrderList := []
    addedKeys := {}

    if (orderStr != "ERROR" && orderStr != "") {
        Loop, Parse, orderStr, `,
        {
            k := Trim(A_LoopField)
            if (keyToLabel.HasKey(k) && !addedKeys.HasKey(k)) {
                SortOrderList.Push({Key: k, Label: keyToLabel[k]})
                addedKeys[k] := true
            }
        }
    }

    ; 未登録のキーがある場合（初回起動や将来の項目追加時）はデフォルト順で補完
    For _, item in defaultList {
        if (!addedKeys.HasKey(item.Key))
            SortOrderList.Push({Key: item.Key, Label: item.Label})
    }
return

; ==============================================================================
; ユーザーカスタムプリセットの変換・INI保存・読み込み処理
; ==============================================================================
GetCurrentSortOrderStr() {
    global SortOrderList
    str := ""
    For _, item in SortOrderList
        str .= (str = "" ? "" : ",") . item.Key
    return str
}

GetCurrentSortValuesStr() {
    Gui, 1:Submit, NoHide
    str := ""
    For _, item in GetDefaultSortOrderList() {
        varName := (item.Key = "lang") ? "V_alang" : ("V_" . item.Key)
        val := %varName%
        if (val != "")
            str .= (str = "" ? "" : ",") . item.Key . ":" . val
    }
    return str
}

ApplySortOrderFromStr(keyStr) {
    global SortOrderList
    keyToLabel := {}
    For _, item in GetDefaultSortOrderList()
        keyToLabel[item.Key] := item.Label

    newOrder := []
    addedKeys := {}
    Loop, Parse, keyStr, `,
    {
        k := Trim(A_LoopField)
        if (keyToLabel.HasKey(k) && !addedKeys.HasKey(k)) {
            newOrder.Push({Key: k, Label: keyToLabel[k]})
            addedKeys[k] := true
        }
    }
    For _, item in GetDefaultSortOrderList() {
        if (!addedKeys.HasKey(item.Key))
            newOrder.Push({Key: item.Key, Label: item.Label})
    }
    SortOrderList := newOrder
}

ApplySortValuesFromStr(valStr) {
    valMap := {}
    Loop, Parse, valStr, `,
    {
        part := Trim(A_LoopField)
        if (part = "")
            continue
        colonPos := InStr(part, ":")
        if (colonPos > 0) {
            k := SubStr(part, 1, colonPos - 1)
            v := SubStr(part, colonPos + 1)
            valMap[k] := v
        }
    }

    For _, item in GetDefaultSortOrderList() {
        ctrlVar := (item.Key = "lang") ? "V_alang" : ("V_" . item.Key)
        if (valMap.HasKey(item.Key) && valMap[item.Key] != "") {
            GuiControl, 1:ChooseString, %ctrlVar%, % valMap[item.Key]
            if (ErrorLevel)
                GuiControl, 1:Choose, %ctrlVar%, 1
        } else {
            GuiControl, 1:Choose, %ctrlVar%, 1
        }
    }
}

SaveUserSortPresetsToIni:
    sep := Chr(31)
    IniDelete, %IniFile%, SortUserPresets
    IniWrite, 1, %IniFile%, SortUserPresets, Initialized
    For idx, up in UserSortPresets {
        line := up.Name . sep . up.Order . sep . up.Values
        IniWrite, %line%, %IniFile%, SortUserPresets, Preset%idx%
    }
return

LoadUserSortPresetsFromIni:
    UserSortPresets := []
    sep := Chr(31)
    IniRead, isInit, %IniFile%, SortUserPresets, Initialized, 0
    Loop {
        IniRead, line, %IniFile%, SortUserPresets, Preset%A_Index%, ERROR
        if (line = "ERROR")
            break
        parts := StrSplit(line, sep)
        if (parts[1] != "")
            UserSortPresets.Push({Name: parts[1], Order: parts[2], Values: parts[3]})
    }
    ; 未初期化（初回起動時）のみ初期プリセットを自動登録して保存
    if (isInit != 1 && UserSortPresets.Length() = 0) {
        For _, dp in GetSortOrderPresets()
            UserSortPresets.Push({Name: dp.Name, Order: dp.Order, Values: dp.Values})
        Gosub, SaveUserSortPresetsToIni
    }
return

; ==============================================================================
; Format (-f) / Extra Options 初期プリセット定義
; ==============================================================================
GetDefaultTextPresets(targetType) {
    if (targetType = "format") {
        return [ {Name: "Best Quality (Default)",  Value: "bv*+ba/b"} ]
    } else {
        return []
    }
}

; ==============================================================================
; Format (-f) / Extra Options 「▼」メニュー表示ハンドラ
; ==============================================================================
OnOpenFormatPresetsMenu:
    ShowTextPresetMenu("format", "V_format", "BtnFormatPresets_TXT")
return

OnOpenExtraPresetsMenu:
    ShowTextPresetMenu("extra", "V_extra_options", "BtnExtraPresets_TXT")
return

ShowTextPresetMenu(targetType, ctrlVar, btnTxtVar) {
    global FormatPresetsList, ExtraPresetsList, Opt_FormatPresetAppend, Opt_ExtraPresetAppend
    global ActiveTextPresetType, ActiveTextPresetCtrlVar

    ActiveTextPresetType    := targetType
    ActiveTextPresetCtrlVar := ctrlVar

    presetList := (targetType = "format") ? FormatPresetsList : ExtraPresetsList
    isAppend   := (targetType = "format") ? Opt_FormatPresetAppend : Opt_ExtraPresetAppend

    GuiControlGet, curVal, 1:, %ctrlVar%
    curVal := Trim(curVal)

    try Menu, TextPresetMenu, DeleteAll

    ; ① プリセット一覧（未登録時は案内を表示）
    if (presetList.Length() > 0) {
        normCur := " " . RegExReplace(curVal, "\s+", " ") . " "
        For idx, item in presetList {
            Menu, TextPresetMenu, Add, % item.Name, OnSelectTextPresetItem
            if (curVal != "") {
                normItem := " " . RegExReplace(Trim(item.Value), "\s+", " ") . " "
                if (normCur = normItem || (isAppend && InStr(normCur, normItem)))
                    Menu, TextPresetMenu, Check, % item.Name
            }
        }
    } else {
        Menu, TextPresetMenu, Add, (No Presets Saved), CustomBtn_DummyClick
        Menu, TextPresetMenu, Disable, (No Presets Saved)
    }
    Menu, TextPresetMenu, Add

    ; ② 適用モード
    Menu, TextPresetMenu, Add, Append Mode (Space-separated), OnToggleTextPresetAppend
    if (isAppend)
        Menu, TextPresetMenu, Check, Append Mode (Space-separated)
    Menu, TextPresetMenu, Add

    ; ③ 保存・管理
    Menu, TextPresetMenu, Add, Save Current as Preset..., OnOpenSaveTextPresetGui
    Menu, TextPresetMenu, Add, Manage Presets...,         OnOpenManageTextPresetsGui
    Menu, TextPresetMenu, Add

    ; ④ クリア・初期化
    Menu, TextPresetMenu, Add, Clear Value,               OnClearTextPresetCtrl

    ; 入力欄が空のときは保存とクリアを無効化
    if (curVal = "") {
        Menu, TextPresetMenu, Disable, Save Current as Preset...
        Menu, TextPresetMenu, Disable, Clear Value
    }

    ShowPopupMenuUnderCtrl("1", btnTxtVar, "TextPresetMenu")
}

OnSelectTextPresetItem:
    global FormatPresetsList, ExtraPresetsList, Opt_FormatPresetAppend, Opt_ExtraPresetAppend
    global ActiveTextPresetType, ActiveTextPresetCtrlVar

    presetList := (ActiveTextPresetType = "format") ? FormatPresetsList : ExtraPresetsList
    isAppend   := (ActiveTextPresetType = "format") ? Opt_FormatPresetAppend : Opt_ExtraPresetAppend

    selectedVal := ""
    For _, item in presetList {
        if (item.Name = A_ThisMenuItem) {
            selectedVal := item.Value
            break
        }
    }
    if (selectedVal = "")
        return

    GuiControlGet, curVal, 1:, %ActiveTextPresetCtrlVar%
    curVal := Trim(curVal)

    if (isAppend && curVal != "")
        newVal := curVal . " " . selectedVal
    else
        newVal := selectedVal

    GuiControl, 1:Text, %ActiveTextPresetCtrlVar%, %newVal%
    UpdateAllComboClearBtns()
return

OnToggleTextPresetAppend:
    global Opt_FormatPresetAppend, Opt_ExtraPresetAppend, ActiveTextPresetType
    if (ActiveTextPresetType = "format")
        Opt_FormatPresetAppend := !Opt_FormatPresetAppend
    else
        Opt_ExtraPresetAppend := !Opt_ExtraPresetAppend
    Gosub, SaveTextPresetsToIni
return

OnClearTextPresetCtrl:
    global ActiveTextPresetCtrlVar
    GuiControl, 1:Choose, %ActiveTextPresetCtrlVar%, 1
    GuiControl, 1:Text, %ActiveTextPresetCtrlVar%,
    UpdateAllComboClearBtns()
return

OnOpenSaveTextPresetGui:
    global ActiveTextPresetType, ActiveTextPresetCtrlVar
    ShowSaveTextPresetWindow(ActiveTextPresetType, ActiveTextPresetCtrlVar)
return

OnOpenManageTextPresetsGui:
    global ActiveTextPresetType, ActiveTextPresetCtrlVar
    ShowManageTextPresetsWindow(ActiveTextPresetType, ActiveTextPresetCtrlVar)
return

; ==============================================================================
; Format / Extra Options プリセット保存ダイアログ（共通）
; ==============================================================================
ShowSaveTextPresetWindow(targetType, ctrlVar) {
    global
    HideAllCustomTooltips()
    Gui, 1:+Disabled

    SaveTargetType    := targetType
    SaveTargetCtrlVar := ctrlVar
    presetList := (targetType = "format") ? FormatPresetsList : ExtraPresetsList
    winTitle   := (targetType = "format") ? "Save Format (-f) Preset" : "Save Extra Options Preset"

    GuiControlGet, curTextVal, 1:, %ctrlVar%
    curTextVal := Trim(curTextVal)

    Gui, SaveTextPreset:New, +Owner1 +LabelSaveTextPresetGui +Delimiter`n, %winTitle%
    Gui, SaveTextPreset:Color, 414756, 272C3A

    Gui, SaveTextPreset:Font, s10 bold cE8F3FD, Segoe UI
    Gui, SaveTextPreset:Add, Text, x15 y14, Preset Name (select existing to overwrite or type new):

    existingNames := ""
    For _, item in presetList
        existingNames .= (existingNames = "" ? "" : "`n") . item.Name

    Gui, SaveTextPreset:Font, s11 normal cF3F8FE, Segoe UI
    Gui, SaveTextPreset:Add, ComboBox, vV_NewTextPresetName hwndhCb_TxtPresetName x15 y38 w390, %existingNames%
    SetComboCueBanner(hCb_TxtPresetName, "Enter preset name...")

    Gui, SaveTextPreset:Font, s10 bold cE8F3FD, Segoe UI
    Gui, SaveTextPreset:Add, Text, x15 y74, Value to Save:
    Gui, SaveTextPreset:Font, s11 normal cF3F8FE, Segoe UI
    Gui, SaveTextPreset:Add, Edit, vV_NewTextPresetVal x15 y96 w390 h26, %curTextVal%

    AddCustomBtn("BtnTxtPresetSave",   "x210 y136 w92 h32", "SaveTextPresetConfirm",  "Save",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SaveTextPreset", "s12 w600")
    AddCustomBtn("BtnTxtPresetCancel", "x313 y136 w92 h32", "SaveTextPresetGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "SaveTextPreset", "s12 w600")
    Gui, SaveTextPreset:Add, Button, x0 y0 w0 h0 Default Hidden gSaveTextPresetConfirm ;EnterキーでSave実行

    Gui, SaveTextPreset:Show, w420 h182
    GuiControl, SaveTextPreset:Focus, V_NewTextPresetName
    return

SaveTextPresetConfirm:
    Gui, SaveTextPreset:Submit, NoHide
    pName := Trim(V_NewTextPresetName)
    pVal  := Trim(V_NewTextPresetVal)

    if (pName = "" || pVal = "") {
        Gui, SaveTextPreset:+OwnDialogs
        MsgBox, 48, Input Required, Please enter both a preset name and a value.
        return
    }

    targetList := (SaveTargetType = "format") ? FormatPresetsList : ExtraPresetsList
    foundIdx := 0
    For idx, item in targetList {
        if (item.Name = pName) {
            foundIdx := idx
            break
        }
    }

    if (foundIdx > 0) {
        Gui, SaveTextPreset:+OwnDialogs
        MsgBox, 52, Overwrite Preset, Preset "%pName%" already exists.`nOverwrite it?
        IfMsgBox, No
            return
        targetList[foundIdx] := {Name: pName, Value: pVal}
    } else {
        targetList.Push({Name: pName, Value: pVal})
    }

    Gosub, SaveTextPresetsToIni
    Gosub, SaveTextPresetGuiClose
return

SaveTextPresetGuiClose:
SaveTextPresetGuiEscape:
    CleanupGuiButtons("SaveTextPreset")
    Gui, 1:-Disabled
    Gui, SaveTextPreset:Destroy
    Gui, 1:Show
return
}

; ==============================================================================
; Format / Extra Options プリセット管理ウィンドウ（共通・ダブルクリックリネーム対応版）
; ==============================================================================
ShowManageTextPresetsWindow(targetType, ctrlVar) {
    global
    HideAllCustomTooltips()
    Gui, 1:+Disabled

    ManageTargetType    := targetType
    ManageTargetCtrlVar := ctrlVar
    CurrentTxtPresetRow := 0

    srcList  := (targetType = "format") ? FormatPresetsList : ExtraPresetsList
    winTitle := (targetType = "format") ? "Manage Format (-f) Presets" : "Manage Extra Options Presets"

    TempTextPresets := []
    For _, item in srcList
        TempTextPresets.Push({Name: item.Name, Value: item.Value})

    Gui, ManageTxtPresets:New, +Owner1 +Resize +MinSize585x360 +LabelManageTxtPresetsGui +Delimiter`n, %winTitle%
    Gui, ManageTxtPresets:Color, 414756, 272C3A
    Gui, ManageTxtPresets:Font, s11 cE9EEF4, Segoe UI

    Gui, ManageTxtPresets:Add, ListView, vV_TxtPresetLV hwndhTxtPresetLV gOnTxtPresetSelect x15 y15 w580 h185 -Multi AltSubmit NoSort Background434958 cF3F8FE, Preset Name`nValue / Arguments
    RegisterZebraListView(hTxtPresetLV)
    LoadListViewColWidths("ManageTxtPresets", "V_TxtPresetLV", "ManageTxtPresets_" targetType, [200, 355])

    For _, item in TempTextPresets
        LV_Add("", item.Name, item.Value)

    Gui, ManageTxtPresets:Font, s10 bold cE8F3FD
    Gui, ManageTxtPresets:Add, Text, vLbl_TxtPreName x15 y212, Preset Name (Double-click row to rename):
    Gui, ManageTxtPresets:Add, Text, vLbl_TxtPreVal  x225 y212, Value / Arguments:

    Gui, ManageTxtPresets:Font, s11 normal cF3F8FE
    Gui, ManageTxtPresets:Add, Edit, vV_EditTxtPreName x15 y234 w200 h26
    Gui, ManageTxtPresets:Add, Edit, vV_EditTxtPreVal  x225 y234 w370 h26

    AddCustomBtn("BtnTxtPreAdd",     "x15 y270 w60 h28",  "TxtPresetAdd",             "Add",              "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "w600 s10")
    AddCustomBtn("BtnTxtPreUpdate",  "x80 y270 w68 h28",  "TxtPresetUpdate",          "Update",           "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "w600 s10")
    AddCustomBtn("BtnTxtPreDel",     "x153 y270 w64 h28", "TxtPresetDelete",          "Delete",           "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "w600 s10")
    AddCustomBtn("BtnTxtPreUp",      "x223 y270 w32 h28", "TxtPresetMoveUp",          "↑",                "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "s11 w600")
    AddCustomBtn("BtnTxtPreDown",    "x259 y270 w32 h28", "TxtPresetMoveDown",        "↓",                "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "s11 w600")
    AddCustomBtn("BtnTxtPreLoad",    "x299 y270 w56 h28", "TxtPresetLoadToMain",      "Load",             "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "w600 s10")
    AddCustomBtn("BtnTxtPreRename",  "x360 y270 w70 h28", "TxtPresetRename",          "Rename",           "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "w600 s10")
    AddCustomBtn("BtnTxtPreRestore", "x475 y270 w120 h28","TxtPresetRestoreDefaults", "Restore Defaults", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "w600 s10")

    SetCustomBtnEnable("BtnTxtPreUpdate", 0)
    SetCustomBtnEnable("BtnTxtPreDel", 0)
    SetCustomBtnEnable("BtnTxtPreUp", 0)
    SetCustomBtnEnable("BtnTxtPreDown", 0)
    SetCustomBtnEnable("BtnTxtPreLoad", 0)
    SetCustomBtnEnable("BtnTxtPreRename", 0)

    AddCustomBtn("BtnTxtPreSave",   "x395 y314 w95 h34", "TxtPresetSaveAll",         "Save",   "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "s12 w600")
    AddCustomBtn("BtnTxtPreCancel", "x500 y314 w95 h34", "ManageTxtPresetsGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ManageTxtPresets", "s12 w600")

    showOpts := GetWindowShowOpts("ManageTxtPresets_" targetType, 610, 364)
    Gui, ManageTxtPresets:Show, %showOpts%
    ApplyWindowPos("ManageTxtPresets", "ManageTxtPresets_" targetType)
    return

ManageTxtPresetsGuiSize:
    If (A_EventInfo = 1)
        return
    lvW := A_GuiWidth - 30
    lvH := A_GuiHeight - 179
    GuiControl, ManageTxtPresets:Move, V_TxtPresetLV, % "w" lvW " h" lvH

    lblY     := A_GuiHeight - 152
    editY    := A_GuiHeight - 130
    subBtnY  := A_GuiHeight - 94
    mainBtnY := A_GuiHeight - 50

    GuiControl, ManageTxtPresets:MoveDraw, Lbl_TxtPreName, % "y" lblY
    GuiControl, ManageTxtPresets:MoveDraw, Lbl_TxtPreVal,  % "y" lblY
    GuiControl, ManageTxtPresets:MoveDraw, V_EditTxtPreName, % "y" editY
    GuiControl, ManageTxtPresets:MoveDraw, V_EditTxtPreVal,  % "y" editY " w" (A_GuiWidth - 240)

    MoveCustomBtn("BtnTxtPreAdd",     15,  subBtnY)
    MoveCustomBtn("BtnTxtPreUpdate",  80,  subBtnY)
    MoveCustomBtn("BtnTxtPreDel",     153, subBtnY)
    MoveCustomBtn("BtnTxtPreUp",      223, subBtnY)
    MoveCustomBtn("BtnTxtPreDown",    259, subBtnY)
    MoveCustomBtn("BtnTxtPreLoad",    299, subBtnY)
    MoveCustomBtn("BtnTxtPreRename",  360, subBtnY)
    MoveCustomBtn("BtnTxtPreRestore", A_GuiWidth - 135, subBtnY)

    MoveCustomBtn("BtnTxtPreSave",   A_GuiWidth - 215, mainBtnY)
    MoveCustomBtn("BtnTxtPreCancel", A_GuiWidth - 110, mainBtnY)
return

OnTxtPresetSelect:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    row := LV_GetNext(0)
    cnt := LV_GetCount()

    if (A_GuiEvent = "Normal" || (A_GuiEvent = "I" && InStr(ErrorLevel, "S", true))) {
        SetCustomBtnEnable("BtnTxtPreDel",    (row > 0))
        SetCustomBtnEnable("BtnTxtPreUp",     (row > 1))
        SetCustomBtnEnable("BtnTxtPreDown",   (row > 0 && row < cnt))
        SetCustomBtnEnable("BtnTxtPreLoad",   (row > 0))
        SetCustomBtnEnable("BtnTxtPreRename", (row > 0))
    }

    ; ダブルクリック時：下部の編集欄へロード ＆ リネームダイアログを開く
    if (A_GuiEvent = "DoubleClick" && row > 0) {
        Gosub, TxtPresetLoadToEdit
        Gosub, TxtPresetRename
    }
return

;Enter押下時に選択行を下部の編集欄に反映する処理
TxtPresetLoadToEdit:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    row := LV_GetNext(0)
    if (row > 0) {
        CurrentTxtPresetRow := row
        LV_GetText(pName, row, 1)
        LV_GetText(pVal,  row, 2)
        GuiControl, ManageTxtPresets:, V_EditTxtPreName, %pName%
        GuiControl, ManageTxtPresets:, V_EditTxtPreVal,  %pVal%
        SetCustomBtnEnable("BtnTxtPreUpdate", 1)
    }
return

TxtPresetRename:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 0)
        return
    ShowRenameTextPresetWindow(selRow)
return

TxtPresetAdd:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    Gui, ManageTxtPresets:Submit, NoHide
    pName := Trim(V_EditTxtPreName)
    pVal  := Trim(V_EditTxtPreVal)
    if (pName = "" || pVal = "")
        return

    newRow := LV_Add("Select Focus", pName, pVal)
    LV_Modify(newRow, "Vis")
    CurrentTxtPresetRow := newRow
    cnt := LV_GetCount()
    SetCustomBtnEnable("BtnTxtPreUpdate", 1)
    SetCustomBtnEnable("BtnTxtPreDel",    1)
    SetCustomBtnEnable("BtnTxtPreUp",     (newRow > 1))
    SetCustomBtnEnable("BtnTxtPreDown",   0)
    SetCustomBtnEnable("BtnTxtPreLoad",   1)
    SetCustomBtnEnable("BtnTxtPreRename", 1)
return

TxtPresetUpdate:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    Gui, ManageTxtPresets:Submit, NoHide
    pName := Trim(V_EditTxtPreName)
    pVal  := Trim(V_EditTxtPreVal)
    if (pName = "" || pVal = "")
        return

    if (CurrentTxtPresetRow > 0 && CurrentTxtPresetRow <= LV_GetCount())
        LV_Modify(CurrentTxtPresetRow, "", pName, pVal)
return

TxtPresetDelete:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    selRow := LV_GetNext(0)
    if (selRow > 0) {
        LV_Delete(selRow)
        if (CurrentTxtPresetRow = selRow) {
            CurrentTxtPresetRow := 0
            GuiControl, ManageTxtPresets:, V_EditTxtPreName,
            GuiControl, ManageTxtPresets:, V_EditTxtPreVal,
            SetCustomBtnEnable("BtnTxtPreUpdate", 0)
        } else if (CurrentTxtPresetRow > selRow) {
            CurrentTxtPresetRow--
        }

        ; 削除後の残り行数に応じて再選択し、各ボタン状態を更新
        cnt := LV_GetCount()
        if (cnt > 0) {
            nextRow := (selRow > cnt) ? cnt : selRow
            LV_Modify(nextRow, "Select Focus Vis")
            SetCustomBtnEnable("BtnTxtPreDel",    1)
            SetCustomBtnEnable("BtnTxtPreUp",     (nextRow > 1))
            SetCustomBtnEnable("BtnTxtPreDown",   (nextRow < cnt))
            SetCustomBtnEnable("BtnTxtPreLoad",   1)
            SetCustomBtnEnable("BtnTxtPreRename", 1)
        } else {
            SetCustomBtnEnable("BtnTxtPreDel",    0)
            SetCustomBtnEnable("BtnTxtPreUp",     0)
            SetCustomBtnEnable("BtnTxtPreDown",   0)
            SetCustomBtnEnable("BtnTxtPreLoad",   0)
            SetCustomBtnEnable("BtnTxtPreRename", 0)
        }
    }
return

TxtPresetMoveUp:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 1)
        return
    SwapTxtPresetRows(selRow, selRow - 1)
    if (CurrentTxtPresetRow = selRow)
        CurrentTxtPresetRow := selRow - 1
    else if (CurrentTxtPresetRow = selRow - 1)
        CurrentTxtPresetRow := selRow
    SetCustomBtnEnable("BtnTxtPreUp",   (selRow - 1 > 1))
    SetCustomBtnEnable("BtnTxtPreDown", 1)
return

TxtPresetMoveDown:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    selRow := LV_GetNext(0)
    cnt := LV_GetCount()
    if (selRow = 0 || selRow >= cnt)
        return
    SwapTxtPresetRows(selRow, selRow + 1)
    if (CurrentTxtPresetRow = selRow)
        CurrentTxtPresetRow := selRow + 1
    else if (CurrentTxtPresetRow = selRow + 1)
        CurrentTxtPresetRow := selRow
    SetCustomBtnEnable("BtnTxtPreUp",   1)
    SetCustomBtnEnable("BtnTxtPreDown", (selRow + 1 < cnt))
return

TxtPresetLoadToMain:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    selRow := LV_GetNext(0)
    if (selRow <= 0)
        return
    LV_GetText(pVal, selRow, 2)
    GuiControl, 1:Text, %ManageTargetCtrlVar%, %pVal%
    UpdateAllComboClearBtns()
return

TxtPresetRestoreDefaults:
    Gui, ManageTxtPresets:+OwnDialogs
    MsgBox, 52, Restore Default Presets, Add default presets to the list?`n(Existing presets with the same name will be skipped.)
    IfMsgBox, No
        return

    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    existingMap := {}
    Loop % LV_GetCount() {
        LV_GetText(n, A_Index, 1)
        existingMap[n] := true
    }
    For _, dp in GetDefaultTextPresets(ManageTargetType) {
        if (!existingMap.HasKey(dp.Name))
            LV_Add("", dp.Name, dp.Value)
    }
return

TxtPresetSaveAll:
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    newList := []
    Loop % LV_GetCount() {
        LV_GetText(pName, A_Index, 1)
        LV_GetText(pVal,  A_Index, 2)
        if (pName != "")
            newList.Push({Name: pName, Value: pVal})
    }
    if (ManageTargetType = "format")
        FormatPresetsList := newList
    else
        ExtraPresetsList := newList

    Gosub, SaveTextPresetsToIni
    Gosub, ManageTxtPresetsGuiClose
return

ManageTxtPresetsGuiClose:
ManageTxtPresetsGuiEscape:
    SaveListViewColWidths(hTxtPresetLV, "ManageTxtPresets_" ManageTargetType, 2)
    SaveWindowPos("ManageTxtPresets", "ManageTxtPresets_" ManageTargetType)
    UnregisterZebraListView(hTxtPresetLV)
    CleanupGuiButtons("ManageTxtPresets")
    Gui, 1:-Disabled
    Gui, ManageTxtPresets:Destroy
    Gui, 1:Show
return
}

; ==============================================================================
; Format / Extra Options プリセット名変更（Rename）専用モーダルダイアログ
; ==============================================================================
ShowRenameTextPresetWindow(targetRow) {
    global
    RenameTxtTargetRow := targetRow

    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    LV_GetText(oldName, targetRow, 1)

    HideAllCustomTooltips()
    Gui, ManageTxtPresets:+Disabled
    Gui, RenameTxtPreset:New, +OwnerManageTxtPresets +LabelRenameTxtPresetGui, Rename Preset
    Gui, RenameTxtPreset:Color, 414756, FFFFFF ; ★ コントロール背景色を白(FFFFFF)に変更

    Gui, RenameTxtPreset:Font, s10 bold cE8F3FD, Segoe UI
    Gui, RenameTxtPreset:Add, Text, x15 y14, New Preset Name:

    Gui, RenameTxtPreset:Font, s11 normal c000000, Segoe UI ; ★ 文字色を黒(c000000)に変更
    Gui, RenameTxtPreset:Add, Edit, vV_RenameTxtPresetEdit hwndhEd_TxtRename x15 y38 w350, %oldName%

    AddCustomBtn("BtnTxtRenameOk",     "x170 y78 w92 h32", "RenameTxtPresetConfirm",  "OK",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "RenameTxtPreset", "s12 w600")
    AddCustomBtn("BtnTxtRenameCancel", "x273 y78 w92 h32", "RenameTxtPresetGuiClose", "Cancel", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "RenameTxtPreset", "s12 w600")
    Gui, RenameTxtPreset:Add, Button, x0 y0 w0 h0 Default Hidden gRenameTxtPresetConfirm

    Gui, RenameTxtPreset:Show, w380 h124
    GuiControl, RenameTxtPreset:Focus, V_RenameTxtPresetEdit
    PostMessage, 0x00B1, 0, -1,, ahk_id %hEd_TxtRename%
    return

RenameTxtPresetConfirm:
    Gui, RenameTxtPreset:Submit, NoHide
    newName := Trim(V_RenameTxtPresetEdit)
    if (newName = "") {
        Gui, RenameTxtPreset:+OwnDialogs
        MsgBox, 48, Input Required, Please enter a preset name.
        return
    }

    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV
    Loop % LV_GetCount() {
        if (A_Index != RenameTxtTargetRow) {
            LV_GetText(existName, A_Index, 1)
            if (existName = newName) {
                Gui, RenameTxtPreset:+OwnDialogs
                MsgBox, 48, Duplicate Name, Preset "%newName%" already exists.`nPlease choose a different name.
                return
            }
        }
    }

    LV_GetText(curVal, RenameTxtTargetRow, 2)
    LV_Modify(RenameTxtTargetRow, "Select Focus Vis", newName, curVal)

    ; 現在その行を下部の編集欄にロード中なら、編集欄の名前も同期更新
    if (CurrentTxtPresetRow = RenameTxtTargetRow)
        GuiControl, ManageTxtPresets:, V_EditTxtPreName, %newName%

    Gosub, RenameTxtPresetGuiClose
return

RenameTxtPresetGuiClose:
RenameTxtPresetGuiEscape:
    CleanupGuiButtons("RenameTxtPreset")
    Gui, ManageTxtPresets:-Disabled
    Gui, RenameTxtPreset:Destroy
    Gui, ManageTxtPresets:Show
return
}

SwapTxtPresetRows(row1, row2) {
    Gui, ManageTxtPresets:Default
    Gui, ManageTxtPresets:ListView, V_TxtPresetLV

    LV_GetText(n1, row1, 1)
    LV_GetText(v1, row1, 2)
    LV_GetText(n2, row2, 1)
    LV_GetText(v2, row2, 2)

    LV_Modify(row1, "-Select", n2, v2)
    LV_Modify(row2, "Select Focus", n1, v1)
}

; ==============================================================================
; Format (-f) / Extra Options プリセットの INI 保存・読み込み
; ==============================================================================
SaveTextPresetsToIni:
    sep := Chr(31)
    IniDelete, %IniFile%, FormatPresets
    IniWrite, 1, %IniFile%, FormatPresets, Initialized
    IniWrite, %Opt_FormatPresetAppend%, %IniFile%, FormatPresets, AppendMode
    For idx, item in FormatPresetsList {
        line := item.Name . sep . item.Value
        IniWrite, %line%, %IniFile%, FormatPresets, Preset%idx%
    }

    IniDelete, %IniFile%, ExtraOptionsPresets
    IniWrite, 1, %IniFile%, ExtraOptionsPresets, Initialized
    IniWrite, %Opt_ExtraPresetAppend%, %IniFile%, ExtraOptionsPresets, AppendMode
    For idx, item in ExtraPresetsList {
        line := item.Name . sep . item.Value
        IniWrite, %line%, %IniFile%, ExtraOptionsPresets, Preset%idx%
    }
return

LoadTextPresetsFromIni:
    sep := Chr(31)

    ; 1. Format (-f) プリセット読み込み
    FormatPresetsList := []
    IniRead, fmtInit, %IniFile%, FormatPresets, Initialized, 0
    IniRead, Opt_FormatPresetAppend, %IniFile%, FormatPresets, AppendMode, 0
    Loop {
        IniRead, line, %IniFile%, FormatPresets, Preset%A_Index%, ERROR
        if (line = "ERROR")
            break
        parts := StrSplit(line, sep)
        if (parts[1] != "")
            FormatPresetsList.Push({Name: parts[1], Value: parts[2]})
    }
    if (fmtInit != 1 && FormatPresetsList.Length() = 0) {
        For _, dp in GetDefaultTextPresets("format")
            FormatPresetsList.Push({Name: dp.Name, Value: dp.Value})
    }

    ; 2. Extra Options プリセット読み込み
    ExtraPresetsList := []
    IniRead, extInit, %IniFile%, ExtraOptionsPresets, Initialized, 0
    IniRead, Opt_ExtraPresetAppend, %IniFile%, ExtraOptionsPresets, AppendMode, 0
    Loop {
        IniRead, line, %IniFile%, ExtraOptionsPresets, Preset%A_Index%, ERROR
        if (line = "ERROR")
            break
        parts := StrSplit(line, sep)
        if (parts[1] != "")
            ExtraPresetsList.Push({Name: parts[1], Value: parts[2]})
    }
    if (extInit != 1 && ExtraPresetsList.Length() = 0) {
        For _, dp in GetDefaultTextPresets("extra")
            ExtraPresetsList.Push({Name: dp.Name, Value: dp.Value})
    }

    if (fmtInit != 1 || extInit != 1)
        Gosub, SaveTextPresetsToIni
return


; ==============================================================================
; ツールパス設定用サブGUI
; ==============================================================================
ShowToolPathsWindow() {
    global
    ResolveToolPath("", "", true)
    HideAllCustomTooltips()
    Gui, 1:+Disabled
    Gui, ToolPaths:New, +Owner1 +Resize +MinSize520x325 +LabelToolPathsGui, External Tool Paths
    Gui, ToolPaths:Color, 414756, 272C3A
    Gui, ToolPaths:Font, s10 bold cE8F3FD, Segoe UI

    ; --- 1. yt-dlp ---
    Gui, ToolPaths:Add, Text, x15 y14, yt-dlp.exe (Required):
    Gui, ToolPaths:Add, Text, vLbl_Stat_ytdlp  x220 y14  w480 Right cA5E7A5,
    Gui, ToolPaths:Font, s11 normal cF3F8FE
    Gui, ToolPaths:Add, Edit, vV_Edit_ytdlp hwndhEd_ytdlp gUpdateToolPathsStatus x15 y36 w575 h26, %Path_ytdlp%
    AddCustomBtn("BtnBrw_ytdlp", "x596 y36 w34 h26", "Browse_ytdlp", "…",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")
    AddCustomBtn("BtnClr_ytdlp", "x635 y36 w65 h26", "Clear_ytdlp",  "Auto", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")

    ; --- 2. FFmpeg ---
    Gui, ToolPaths:Font, s10 bold cE8F3FD
    Gui, ToolPaths:Add, Text, x15 y76, ffmpeg.exe (Recommended):
    Gui, ToolPaths:Add, Text, vLbl_Stat_ffmpeg x220 y76  w480 Right cA5E7A5,
    Gui, ToolPaths:Font, s11 normal cF3F8FE
    Gui, ToolPaths:Add, Edit, vV_Edit_ffmpeg hwndhEd_ffmpeg gUpdateToolPathsStatus x15 y98 w575 h26, %Path_ffmpeg%
    AddCustomBtn("BtnBrw_ffmpeg", "x596 y98 w34 h26", "Browse_ffmpeg", "…",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")
    AddCustomBtn("BtnClr_ffmpeg", "x635 y98 w65 h26", "Clear_ffmpeg",  "Auto", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")

    ; --- 3. aria2c ---
    Gui, ToolPaths:Font, s10 bold cE8F3FD
    Gui, ToolPaths:Add, Text, x15 y138, aria2c.exe (Optional):
    Gui, ToolPaths:Add, Text, vLbl_Stat_aria2c x220 y138 w480 Right cA5E7A5,
    Gui, ToolPaths:Font, s11 normal cF3F8FE
    Gui, ToolPaths:Add, Edit, vV_Edit_aria2c hwndhEd_aria2c gUpdateToolPathsStatus x15 y160 w575 h26, %Path_aria2c%
    AddCustomBtn("BtnBrw_aria2c", "x596 y160 w34 h26", "Browse_aria2c", "…",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")
    AddCustomBtn("BtnClr_aria2c", "x635 y160 w65 h26", "Clear_aria2c",  "Auto", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")

    ; --- 4. Deno ---
    Gui, ToolPaths:Font, s10 bold cE8F3FD
    Gui, ToolPaths:Add, Text, x15 y200, deno.exe (Optional):
    Gui, ToolPaths:Add, Checkbox, % "x155 y200 Checked" Disable_deno " vV_Disable_deno hwndhChkDisableDeno gOnToggleDisableDeno", Disable
    Gui, ToolPaths:Add, Text, vLbl_Stat_deno   x235 y200 w465 Right cA5E7A5,
    Gui, ToolPaths:Font, s11 normal cF3F8FE
    Gui, ToolPaths:Add, Edit, vV_Edit_deno hwndhEd_deno gUpdateToolPathsStatus x15 y222 w575 h26, %Path_deno%
    AddCustomBtn("BtnBrw_deno", "x596 y222 w34 h26", "Browse_deno", "…",     "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")
    AddCustomBtn("BtnClr_deno", "x635 y222 w65 h26", "Clear_deno",  "Auto", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s11 w600")

    ; キューバナー（未入力時の薄いガイド文字）
    cueText := "Auto-detect (App folder / bin / System PATH)"
    SetEditCueBanner(hEd_ytdlp,  cueText)
    SetEditCueBanner(hEd_ffmpeg, cueText)
    SetEditCueBanner(hEd_aria2c, cueText)
    SetEditCueBanner(hEd_deno,   cueText)

    ; 下部操作ボタン
    Gui, ToolPaths:Font, bold s13
    AddCustomBtn("BtnPathsOpenDir", "x15 y275 w155 h34",  "ToolPathsOpenAppDir", "Open App Folder", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s12 w600")
    AddCustomBtn("BtnPathsSave",    "x500 y275 w95 h34",  "ToolPathsSave",       "Save",            "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s12 w600")
    AddCustomBtn("BtnPathsCancel",  "x605 y275 w95 h34",  "ToolPathsGuiClose",   "Cancel",          "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "ToolPaths", "s12 w600")

    UpdateToolPathsStatus()
    Gosub, OnToggleDisableDeno

    ;External Tool Paths 内のツールチップ一括登録
    RegisterCustomTooltip(hChkDisableDeno, "Disable Deno"
        , "Prevents adding --js-runtimes for Deno while`nkeeping the configured path above.", 345, 97, "TopRight", 300, "ToolPaths")

    toolMap := {ytdlp: "yt-dlp.exe", ffmpeg: "ffmpeg.exe", aria2c: "aria2c.exe", deno: "deno.exe"}
    For key, exeName in toolMap {
        RegisterBtnTooltip("BtnBrw_" key, "Browse " exeName
            , "Select the " exeName " executable file manually.", 330, 80, "TopLeft", 600)
        RegisterBtnTooltip("BtnClr_" key, "Auto-Detect " exeName
            , "Clears the custom path and auto-detects " exeName "`nfrom the app folder, bin/tools, or System PATH.", 365, 97, "TopLeft", 600)
    }

    RegisterBtnTooltip("BtnPathsOpenDir", "Open App Folder"
        , "Opens the GAWA Downloader folder in File Explorer.", 355, 80, "TopRight", 600)
    RegisterBtnTooltip("BtnPathsSave", "Save Tool Paths"
        , "Applies and saves the configured executable paths.", 340, 80, "TopLeft", 600)
    RegisterBtnTooltip("BtnPathsCancel", "Cancel"
        , "Closes this window without saving changes.", 300, 80, "TopLeft", 600)

    showOpts := GetWindowShowOpts("ToolPaths", 715, 325)
    Gui, ToolPaths:Show, %showOpts%
    return

; ウィンドウリサイズ追従（statW の調整）
ToolPathsGuiSize:
    If (A_EventInfo = 1)
        return
    editW   := A_GuiWidth - 140
    brwX    := A_GuiWidth - 119
    clrX    := A_GuiWidth - 80
    btnY    := A_GuiHeight - 48

    For idx, t in ["ytdlp", "ffmpeg", "aria2c", "deno"] {
        GuiControl, ToolPaths:Move, V_Edit_%t%, % "w" editW
        statW := (t = "deno") ? (A_GuiWidth - 250) : (A_GuiWidth - 235)
        GuiControl, ToolPaths:MoveDraw, Lbl_Stat_%t%, % "w" statW
        yPos := (idx = 1) ? 36 : (idx = 2) ? 98 : (idx = 3) ? 160 : 222
        MoveCustomBtn("BtnBrw_" t, brwX, yPos)
        MoveCustomBtn("BtnClr_" t, clrX, yPos)
    }
    MoveCustomBtn("BtnPathsOpenDir", 15, btnY)
    MoveCustomBtn("BtnPathsSave",    A_GuiWidth - 215, btnY)
    MoveCustomBtn("BtnPathsCancel",  A_GuiWidth - 110, btnY)
return

; 個別ファイル選択ダイアログ
Browse_ytdlp:
    SelectToolExe("yt-dlp.exe", "V_Edit_ytdlp")
return
Browse_ffmpeg:
    SelectToolExe("ffmpeg.exe", "V_Edit_ffmpeg")
return
Browse_aria2c:
    SelectToolExe("aria2c.exe", "V_Edit_aria2c")
return
Browse_deno:
    SelectToolExe("deno.exe", "V_Edit_deno")
return

; クリア（自動検出へ戻す）
Clear_ytdlp:
    GuiControl, ToolPaths:, V_Edit_ytdlp,
    UpdateToolPathsStatus()
return
Clear_ffmpeg:
    GuiControl, ToolPaths:, V_Edit_ffmpeg,
    UpdateToolPathsStatus()
return
Clear_aria2c:
    GuiControl, ToolPaths:, V_Edit_aria2c,
    UpdateToolPathsStatus()
return
Clear_deno:
    GuiControl, ToolPaths:, V_Edit_deno,
    UpdateToolPathsStatus()
return

; アプリのフォルダを開く（ユーザーがexeを配置しやすいように）
ToolPathsOpenAppDir:
    Run, explorer.exe "%A_ScriptDir%"
return

; 保存処理
ToolPathsSave:
    Gui, ToolPaths:Submit, NoHide
    Path_ytdlp   := Trim(V_Edit_ytdlp,  " `t""")
    Path_ffmpeg  := Trim(V_Edit_ffmpeg, " `t""")
    Path_aria2c  := Trim(V_Edit_aria2c, " `t""")
    Path_deno    := Trim(V_Edit_deno,   " `t""")
    Disable_deno := V_Disable_deno  ; 
    ResolveToolPath("", "", true)
    Gosub, SaveSettings
    Gosub, ToolPathsGuiClose
return

ToolPathsGuiClose:
ToolPathsGuiEscape:
    CleanupGuiTooltips("ToolPaths") ; 
    SaveWindowPos("ToolPaths", "ToolPaths")
    CleanupGuiButtons("ToolPaths")
    Gui, 1:-Disabled
    Gui, ToolPaths:Destroy
    Gui, 1:Show
return
}

;Disableチェックボックス切り替え時の処理
OnToggleDisableDeno:
    Gui, ToolPaths:Submit, NoHide
    if (V_Disable_deno) {
        GuiControl, ToolPaths:Disable, V_Edit_deno
        SetCustomBtnEnable("BtnBrw_deno", 0)
        SetCustomBtnEnable("BtnClr_deno", 0)
    } else {
        GuiControl, ToolPaths:Enable, V_Edit_deno
        SetCustomBtnEnable("BtnBrw_deno", 1)
        SetCustomBtnEnable("BtnClr_deno", 1)
    }
    UpdateToolPathsStatus()
return

UpdateToolPathsStatus() {
    Gui, ToolPaths:Submit, NoHide
    tools := {ytdlp: "yt-dlp.exe", ffmpeg: "ffmpeg.exe", aria2c: "aria2c.exe", deno: "deno.exe"}
    For key, exeName in tools {
        ;Denoが無効化されている場合の専用ステータス表示
        if (key = "deno" && V_Disable_deno) {
            Gui, ToolPaths:Font, s9 bold c9BA5B0, Segoe UI
            GuiControl, ToolPaths:Font, Lbl_Stat_deno
            GuiControl, ToolPaths:, Lbl_Stat_deno, • Disabled (No --js-runtimes)
            continue
        }

        inputVal := Trim(V_Edit_%key%, " `t""")
        resolved := ResolveToolPath(exeName, inputVal)
        if (resolved != "") {
            Gui, ToolPaths:Font, s9 bold cA5E7A5, Segoe UI
            GuiControl, ToolPaths:Font, Lbl_Stat_%key%
            GuiControl, ToolPaths:, Lbl_Stat_%key%, % "✓ " resolved
        } else {
            Gui, ToolPaths:Font, s9 bold cFF8080, Segoe UI
            GuiControl, ToolPaths:Font, Lbl_Stat_%key%
            GuiControl, ToolPaths:, Lbl_Stat_%key%, ✕ Not Found
        }
    }
}

SelectToolExe(exeName, targetEditVar) {
    Gui, ToolPaths:+OwnDialogs
    FileSelectFile, selectedFile, 3, %A_ScriptDir%, Select %exeName%, Executable (*.exe)
    if (selectedFile != "") {
        GuiControl, ToolPaths:, %targetEditVar%, %selectedFile%
        UpdateToolPathsStatus()
    }
}

CreateTempBatPath() {
    Random, rnd, 1000, 9999
    return A_Temp "\gawa_" A_Now "_" A_TickCount "_" rnd ".bat"
}

; ==============================================================================
; ダークテーマ対応・高コントラスト Edit用カスタムキューバナー（RGB指定対応版）
; ==============================================================================
global pEditCueBannerCb := 0

SetEditCueBanner(hwnd, text, colorRGB := 0x8D96AC) { ; デフォルト色: #8D96AC
    global pEditCueBannerCb
    static CueMap := {}
    if (!hwnd) ; ダミー呼び出し（CueMap取得用）のときはここで返す
        return CueMap

    if (!pEditCueBannerCb)
        pEditCueBannerCb := RegisterCallback("EditCueBannerProc", "Fast")

    if (!CueMap.HasKey(hwnd)) {
        DllCall("comctl32\SetWindowSubclass", "Ptr", hwnd, "Ptr", pEditCueBannerCb, "Ptr", hwnd, "Ptr", 0)
    }
    ; RGB (0xRRGGBB) を Windows API用の BGR (0xBBGGRR) に自動変換して保存
    colorBGR := ((colorRGB & 0xFF) << 16) | (colorRGB & 0xFF00) | ((colorRGB >> 16) & 0xFF)
    CueMap[hwnd] := { text: text, color: colorBGR }
    DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
    return CueMap
}

EditCueBannerProc(hWnd, uMsg, wParam, lParam, uIdSubclass, dwRefData) {
    global pEditCueBannerCb
    static WM_PAINT := 0x000F, WM_SETFOCUS := 0x0007, WM_KILLFOCUS := 0x0008, WM_NCDESTROY := 0x0082
    CueMap := SetEditCueBanner(0, "")

    if (uMsg = WM_SETFOCUS || uMsg = WM_KILLFOCUS) {
        DllCall("InvalidateRect", "Ptr", hWnd, "Ptr", 0, "Int", 1)
    } else if (uMsg = WM_PAINT && CueMap.HasKey(hWnd)) {
        res := DllCall("comctl32\DefSubclassProc", "Ptr", hWnd, "UInt", uMsg, "Ptr", wParam, "Ptr", lParam, "Ptr")
        ; テキストが空 かつ フォーカスが外れている時だけプレースホルダーを描画
        if (DllCall("GetWindowTextLengthW", "Ptr", hWnd) = 0 && DllCall("GetFocus", "Ptr") != hWnd) {
            info := CueMap[hWnd]
            hdc := DllCall("GetDC", "Ptr", hWnd, "Ptr")
            VarSetCapacity(rc, 16, 0)
            DllCall("GetClientRect", "Ptr", hWnd, "Ptr", &rc)
            NumPut(NumGet(rc, 0, "Int") + 6, rc, 0, "Int")
            NumPut(NumGet(rc, 4, "Int") - 2, rc, 4, "Int")
            hFont := DllCall("SendMessage", "Ptr", hWnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr") ; WM_GETFONT
            hOldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr")
            DllCall("SetBkMode", "Ptr", hdc, "Int", 1) ; TRANSPARENT
            DllCall("SetTextColor", "Ptr", hdc, "UInt", info.color)
            DllCall("DrawTextW", "Ptr", hdc, "WStr", info.text, "Int", -1, "Ptr", &rc, "UInt", 0x8024)
            DllCall("SelectObject", "Ptr", hdc, "Ptr", hOldFont)
            DllCall("ReleaseDC", "Ptr", hWnd, "Ptr", hdc)
        }
        return res
    } else if (uMsg = WM_NCDESTROY) {
        CueMap.Delete(hWnd)
        ; ★登録時と同じポインタを渡して確実に解除する
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hWnd, "Ptr", pEditCueBannerCb, "Ptr", uIdSubclass)
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hWnd, "UInt", uMsg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

; ==============================================================================
; ツール実行パス解決関数（手動指定 → 同階層/bin/tools → 環境変数PATH）
; ==============================================================================
ResolveToolPath(exeName, customPath := "", resetCache := false) {
    static PathCache := {}
    if (resetCache) {
        PathCache := {}
        return ""
    }

    ; 1. 手動指定パスが有効なら最優先
    if (customPath != "" && FileExist(customPath))
        return customPath

    ; 2. アプリと同階層、または bin / tools フォルダ内を確認
    localCandidates := [ A_ScriptDir "\" exeName
                       , A_ScriptDir "\bin\" exeName
                       , A_ScriptDir "\tools\" exeName ]
    For idx, path in localCandidates {
        if FileExist(path)
            return path
    }

    ; 3. 環境変数 PATH から検索（where.exe を利用・初回のみ実行してキャッシュ）
    if (PathCache.HasKey(exeName))
        return FileExist(PathCache[exeName]) ? PathCache[exeName] : ""

    tmpWhere := A_Temp "\gawa_where_" A_TickCount ".txt"
    RunWait, %ComSpec% /c where %exeName% > "%tmpWhere%" 2>nul, , Hide
    if FileExist(tmpWhere) {
        FileRead, foundOut, %tmpWhere%
        FileDelete, %tmpWhere%
        Loop, Parse, foundOut, `n, `r
        {
            p := Trim(A_LoopField)
            if (p != "" && FileExist(p)) {
                PathCache[exeName] := p
                return p
            }
        }
    }
    PathCache[exeName] := ""
    return ""
}

; yt-dlp.exe のパスを取得し、見つからなければ警告して設定GUIを開く
GetYtdlpExeOrWarn() {
    global Path_ytdlp
    exe := ResolveToolPath("yt-dlp.exe", Path_ytdlp)
    if (exe = "") {
        Gui, 1:+OwnDialogs
        MsgBox, 48, Error, yt-dlp.exe was not found.`nPlease place it in the application folder or specify its path in External Tool Paths.
        ShowToolPathsWindow()
        return ""
    }
    return exe
}

; ==============================================================================
; ComboBox 右端クリアボタン（×）管理処理（ホバー・押下エフェクト対応版）
; ==============================================================================
; デフォルト引数の記号を "✕" から "×" に、フォントサイズを 14 から 16 に変更
SetupComboClearBtn(ctrlVar, symbol := "×", fontSize := 19, fontStyle := 0) {
    global ComboClearMap
    if (!IsObject(ComboClearMap))
        ComboClearMap := {}

    GuiControlGet, hCombo, 1:Hwnd, %ctrlVar%
    GuiControlGet, pos, 1:Pos, %ctrlVar%

    WinSet, Style, +0x04000000, ahk_id %hCombo% ; WS_CLIPSIBLINGS

    btnW := S_Val(16)
    btnH := posH - 4
    btnX := posX + posW - 18 - btnW
    btnY := posY + 2

    Gui, 1:Add, Picture, % "x" btnX " y" btnY " w" btnW " h" btnH " +0x04000000 gCustomBtn_DummyClick Hidden hwndhClearPic"

    hBmpNormal := CreateClearBtnBitmap(btnW, btnH, 0xFFFFFFFF, 0xFF808AA2, symbol, S_Val(fontSize), fontStyle, 0, 0)
    hBmpHover  := CreateClearBtnBitmap(btnW, btnH, 0xFFE6EAF0, 0xFF111111, symbol, S_Val(fontSize), fontStyle, 0, 0)
    hBmpPress  := CreateClearBtnBitmap(btnW, btnH, 0xFFD0D6E0, 0xFF000000, symbol, S_Val(fontSize), fontStyle, 1, 1)
    GuiControl, 1:, %hClearPic%, HBITMAP:*%hBmpNormal%

    hEdit := DllCall("GetWindow", "Ptr", hCombo, "UInt", 5, "Ptr")
    if (hEdit)
        SendMessage, 0x00D3, 0x0002, % (btnW + 2) << 16,, ahk_id %hEdit%

    infoObj := { ctrlVar: ctrlVar, hCombo: hCombo, hTxt: hClearPic
               , hBmpNormal: hBmpNormal, hBmpHover: hBmpHover, hBmpPress: hBmpPress }
    ComboClearMap[ctrlVar]   := infoObj
    ComboClearMap[hClearPic] := infoObj
}

; GDI+ で単色背景＋中央揃えの任意記号HBITMAPを生成する関数（オフセット対応）
CreateClearBtnBitmap(w, h, argbBg, argbFg, symbol := "×", fontSize := 19, fontStyle := 0, offX := 0, offY := 0) {
    global GdipToken
    if (!GdipToken) {
        if !DllCall("GetModuleHandle", "Str", "gdiplus", "Ptr")
            DllCall("LoadLibrary", "Str", "gdiplus")
        VarSetCapacity(si, 24, 0), NumPut(1, si, 0, "UInt")
        DllCall("gdiplus\GdiplusStartup", "Ptr*", GdipToken, "Ptr", &si, "Ptr", 0)
    }

    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", w, "Int", h, "Int", 0, "Int", 0x26200A, "Ptr", 0, "Ptr*", pBitmap)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", pBitmap, "Ptr*", pGraphics)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", pGraphics, "Int", 4) ; AntiAlias

    ; 背景色で塗りつぶし
    DllCall("gdiplus\GdipGraphicsClear", "Ptr", pGraphics, "UInt", argbBg)

    ; 中央（＋オフセット分ずらした位置）に指定された記号を描画
    DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Segoe UI", "Ptr", 0, "Ptr*", pFamily)
    DllCall("gdiplus\GdipCreateFont", "Ptr", pFamily, "Float", fontSize, "Int", fontStyle, "Int", 0, "Ptr*", pFont)
    DllCall("gdiplus\GdipCreateStringFormat", "Int", 0, "Int", 0, "Ptr*", pFormat)
    DllCall("gdiplus\GdipSetStringFormatAlign", "Ptr", pFormat, "Int", 1)     ; Center
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "Ptr", pFormat, "Int", 1) ; Middle
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbFg, "Ptr*", pBrush)

    VarSetCapacity(rectF, 16, 0)
    NumPut(offX, rectF, 0, "Float"), NumPut(offY, rectF, 4, "Float")
    NumPut(w,    rectF, 8, "Float"), NumPut(h,    rectF, 12, "Float")
    DllCall("gdiplus\GdipDrawString", "Ptr", pGraphics, "WStr", symbol, "Int", -1, "Ptr", pFont, "Ptr", &rectF, "Ptr", pFormat, "Ptr", pBrush)

    ; HBITMAP に変換してリソース解放
    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", pBitmap, "Ptr*", hBitmap, "UInt", argbBg)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", pBrush)
    DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", pFormat)
    DllCall("gdiplus\GdipDeleteFont", "Ptr", pFont)
    DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", pFamily)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", pGraphics)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", pBitmap)

    return hBitmap
}


OnClearableComboChange:
    UpdateComboClearBtn(A_GuiControl)
return

UpdateComboClearBtn(ctrlVar) {
    global ComboClearMap
    info := ComboClearMap[ctrlVar]
    if (!IsObject(info))
        return

    isEnabled := DllCall("IsWindowEnabled", "Ptr", info.hCombo)
    GuiControlGet, txt, 1:, %ctrlVar%

    if (txt != "" && isEnabled) {
        GuiControl, 1:Show, % info.hTxt
        DllCall("SetWindowPos", "Ptr", info.hTxt, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    } else {
        GuiControl, 1:Hide, % info.hTxt
    }
}

; 登録されたすべてのクリアボタンの表示を一括更新
UpdateAllComboClearBtns() {
    global ComboClearMap
    For key, info in ComboClearMap {
        if (info.HasKey("hTxt") && info.ctrlVar = key)
            UpdateComboClearBtn(key)
    }
}

SaveAria2ExcludeToIni:
    sep := Chr(31)
    IniDelete, %IniFile%, Aria2Exclude
    For idx, item in Aria2ExcludeList {
        line := item.Enabled . sep . item.Pattern . sep . item.Note
        IniWrite, %line%, %IniFile%, Aria2Exclude, Rule%idx%
    }
return

LoadAria2ExcludeFromIni:
    Aria2ExcludeList := []
    sep := Chr(31)
    Loop {
        IniRead, line, %IniFile%, Aria2Exclude, Rule%A_Index%, ERROR
        if (line = "ERROR")
            break
        parts := StrSplit(line, sep)
        Aria2ExcludeList.Push({Enabled: parts[1], Pattern: parts[2], Note: parts[3]})
    }
return

Fu_IsAudioOnlyFormat(fmtStr) {
	global IniFile
	fmtStr := Trim(fmtStr)
	if (fmtStr = "")
		return false

	; settings.ini にカスタム音声IDが定義されていれば読み込む（カンマ区切り）
	IniRead, customIds, %IniFile%, AudioExtract, CustomAudioIds, %A_Space%
	customIdMap := {}
	Loop, Parse, customIds, `,
	{
		cid := Trim(A_LoopField)
		if (cid != "")
			customIdMap[cid] := true
	}

	; 「/」で区切られたフォールバック候補をすべてチェック
	Loop, Parse, fmtStr, /
	{
		part := Trim(A_LoopField)
		if (part = "")
			return false

		; フィルター部分 [...] を除いた純粋なID名も取得しておく
		baseId := RegExReplace(part, "\[[^\]]+\]+$", "")

		; 1. 音声キーワード指定（ba, bestaudio, wa, worstaudio + 序数/フィルター）
		isAudioKeyword := RegExMatch(part, "i)^(ba|bestaudio|wa|worstaudio)(\.\d+)?\*?(\[[^\]]+\])*$")

		; 2. YouTube等の代表的な音声専用フォーマットID（数値）
		isYtAudioId := RegExMatch(baseId, "^(139|140|141|171|172|249|250|251|256|258|325|327|328|599|600)$")

		; 3. 他サイトの音声専用フォーマットID（SoundCloud / ニコニコ / Bandcamp / Bilibili / TwitCasting 等）
		isSiteAudioId := RegExMatch(baseId, "i)^((http|hls)_(mp3|opus|aac|ogg)_\d+|audio-[a-z0-9_-]+|mp3-\d+|302(16|32|80))$")

		; 4. settings.ini で追加されたカスタムID
		isCustomId := customIdMap.HasKey(baseId)

		if (!isAudioKeyword && !isYtAudioId && !isSiteAudioId && !isCustomId)
			return false
	}
	return true
}

UpdateHistorySortHeader(sortCol, isDesc) {
    static BaseHeaders := ["Date / Time", "Mode", "Site", "Uploader", "Channel", "Video Title", "URL", "Folder / Custom Args", "No."]
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV
    Loop, 9 {
        title := BaseHeaders[A_Index]
        if (A_Index = sortCol)
            title .= isDesc ? " ▼" : " ▲"
        LV_ModifyCol(A_Index, "", title)
    }
}

; ==============================================================================
; 数値専用ComboBox（半角数字のみ許可＋フォーカス喪失時サニタイズ）
; ==============================================================================
SetupNumericCombo(ctrlVar) {
    global NumericComboEditMap, NumericComboHwndMap
    if (!IsObject(NumericComboEditMap)) {
        NumericComboEditMap := {}
        NumericComboHwndMap := {}
        OnMessage(0x0102, "WM_CHAR_Numeric")    ; キー文字入力の制限
        OnMessage(0x0111, "WM_COMMAND_Numeric") ; フォーカス喪失時のチェック
    }


    GuiControlGet, hCombo, 1:Hwnd, %ctrlVar%
    ; ComboBoxの内部EditコントロールのHWNDを取得 (GW_CHILD = 5)
    hEdit := DllCall("GetWindow", "Ptr", hCombo, "UInt", 5, "Ptr")
    if (hEdit) {
        ; ES_NUMBER スタイルを付与（OS標準の数字制限＋IME無効化補助）
        WinSet, Style, +0x2000, ahk_id %hEdit%
        NumericComboEditMap[hEdit]  := ctrlVar
        NumericComboHwndMap[hCombo] := ctrlVar
    }
}

; 半角数字(0-9)と制御キー(Backspace等)以外の文字入力をブロック
WM_CHAR_Numeric(wParam, lParam, msg, hwnd) {
    global NumericComboEditMap
    if (!IsObject(NumericComboEditMap) || !NumericComboEditMap.HasKey(hwnd))
        return

    ; 0〜9 (ASCII 48〜57) および Backspace(8), Ctrl+C(3), Ctrl+V(22), Ctrl+X(24), Ctrl+A(1), Ctrl+Z(26) を許可
    if ((wParam >= 48 && wParam <= 57) || wParam = 8 || wParam = 1 || wParam = 3 || wParam = 22 || wParam = 24 || wParam = 26)
        return

    return 0 ; それ以外の文字（記号・英字・全角文字など）は入力を破棄
}

; 右クリック貼り付けやIME確定などで不正文字が入った場合のために、フォーカスが外れた瞬間に整形
WM_COMMAND_Numeric(wParam, lParam, msg, hwnd) {
    global NumericComboHwndMap
    static CBN_KILLFOCUS := 4

    notifyCode := (wParam >> 16) & 0xFFFF
    if (notifyCode = CBN_KILLFOCUS && IsObject(NumericComboHwndMap) && NumericComboHwndMap.HasKey(lParam)) {
        ctrlVar := NumericComboHwndMap[lParam]
        GuiControlGet, val, 1:, %ctrlVar%
        if (val != "") {
            if RegExMatch(val, "^[\s　]*([0-9]+)[\s　]*$", m) {
                if (val != m1)
                    GuiControl, 1:Text, %ctrlVar%, %m1%
            } else {
                ; 半角数字以外が混ざっていたら即座に消去
                GuiControl, 1:Text, %ctrlVar%,
            }
        }
    }
}

; ==============================================================================
; ウィンドウ位置・サイズの保存関数（物理ピクセル・マルチモニター完全対応版）
; ==============================================================================
SaveWindowPos(guiName, sectionKey) {
    global IniFile
    Gui, %guiName%:+LastFoundExist
    hwnd := WinExist()
    if (!hwnd)
        return

    ; 最小化(IsIconic)や最大化(IsZoomed)状態の場合は異常値になるため保存しない
    if (DllCall("IsIconic", "Ptr", hwnd) || DllCall("IsZoomed", "Ptr", hwnd))
        return

    ; ウィンドウ全体の物理ピクセル矩形（枠・タイトルバー含む）をそのまま取得
    VarSetCapacity(rc, 16, 0)
    if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", &rc)
        return

    x := NumGet(rc, 0, "Int")
    y := NumGet(rc, 4, "Int")
    w := NumGet(rc, 8, "Int") - x
    h := NumGet(rc, 12, "Int") - y

    ; "PHYS" プレフィックスを付けて、旧バージョンの論理サイズデータと区別する
    if (w > 100 && h > 100) {
        IniWrite, PHYS|%x%|%y%|%w%|%h%, %IniFile%, WindowPos, %sectionKey%
    }
}

; ==============================================================================
; ListView カラム幅の保存・復元共通関数
; ==============================================================================
SaveListViewColWidths(hwndLV, sectionKey, colCount) {
    global IniFile
    if (!hwndLV)
        return
    colWStr := ""
    Loop, %colCount% {
        ; LVM_GETCOLUMNWIDTH = 0x101D
        w := DllCall("SendMessage", "Ptr", hwndLV, "UInt", 0x101D, "Ptr", A_Index - 1, "Ptr", 0, "Int")
        if (w <= 0)
            w := 50
        colWStr .= (colWStr = "" ? "" : "|") . w
    }
    IniWrite, %colWStr%, %IniFile%, ColumnWidths, %sectionKey%
}

LoadListViewColWidths(guiName, lvVar, sectionKey, defaultWidths) {
    global IniFile
    Gui, %guiName%:Default
    Gui, %guiName%:ListView, %lvVar%
    IniRead, savedStr, %IniFile%, ColumnWidths, %sectionKey%, ERROR
    savedCols := (savedStr != "ERROR" && savedStr != "") ? StrSplit(savedStr, "|") : []
    useSaved := (savedCols.Length() >= defaultWidths.Length())
    For idx, defW in defaultWidths {
        w := (useSaved && savedCols[idx] != "" && (savedCols[idx] + 0) >= 10) ? (savedCols[idx] + 0) : defW
        LV_ModifyCol(idx, w)
    }
}

SaveHistoryUiState() {
    global IniFile, hHistLV, HistLastSortCol, HistSortDesc
    Gui, DlHistory:Default
    Gui, DlHistory:ListView, V_HistLV

    ; 1. カラム幅を保存（9列分）
    colWStr := ""
    Loop, 9 {
        SendMessage, 0x101D, % (A_Index - 1), 0, SysListView321, A ; LVM_GETCOLUMNWIDTH
        colWStr .= (colWStr = "" ? "" : "|") . ErrorLevel
    }
    IniWrite, %colWStr%, %IniFile%, HistoryUI, ColWidths

    ; 2. カラムの並び順を保存（9列分）
    VarSetCapacity(ordArr, 36, 0)
    if DllCall("SendMessage", "Ptr", hHistLV, "UInt", 0x103B, "Ptr", 9, "Ptr", &ordArr) {
        colOrdStr := ""
        Loop, 9 {
            colOrdStr .= (colOrdStr = "" ? "" : "|") . NumGet(ordArr, (A_Index - 1) * 4, "Int")
        }
        IniWrite, %colOrdStr%, %IniFile%, HistoryUI, ColOrder
    }

    ; 3. ソート状態（列番号・昇順/降順）を保存
    IniWrite, %HistLastSortCol%, %IniFile%, HistoryUI, SortCol
    IniWrite, % (HistSortDesc ? 1 : 0), %IniFile%, HistoryUI, SortDesc

    ; 4. ウィンドウ位置・サイズを保存
    SaveWindowPos("DlHistory", "DlHistory")
}

; --- スクリプト末尾の関数群 ---
WM_NOTIFY_HistLV(wParam, lParam) {
    global hHistLV
    hwndFrom := NumGet(lParam + 0, 0, "Ptr")
    code     := NumGet(lParam + 0, A_PtrSize * 2, "Int")
    ; NM_CUSTOMDRAW (-12) かつ 対象が Download History の ListView
    if (hwndFrom = hHistLV && code = -12) {
        drawStage := NumGet(lParam + 0, A_PtrSize * 3, "UInt")
        if (drawStage = 0x1) ; CDDS_PREPAINT
            return 0x20      ; CDRF_NOTIFYITEMDRAW
        if (drawStage = 0x10001) { ; CDDS_ITEMPREPAINT
            rowIdx := NumGet(lParam + 0, (A_PtrSize = 8) ? 56 : 36, "UPtr")
            ; 奇数行を少し明るいダークグレー (#2E3444 -> BGR: 0x44342E) にする
            if (Mod(rowIdx, 2) = 1) {
                offBg := (A_PtrSize = 8) ? 84 : 52
                NumPut(0x44342E, lParam + 0, offBg, "UInt")
            }
            return 0x0 ; CDRF_DODEFAULT
        }
    }
}

; ==============================================================================
; ListView 汎用2色交互背景（ゼブラ表示）登録・描画関数
; ==============================================================================
RegisterZebraListView(hwnd) {
    global ZebraListViewMap
    if (!IsObject(ZebraListViewMap))
        ZebraListViewMap := {}
    if (!hwnd)
        return
    ZebraListViewMap[hwnd + 0] := true
    OnMessage(0x004E, "WM_NOTIFY_ZebraLV")
}

UnregisterZebraListView(hwnd) {
    global ZebraListViewMap
    if (!IsObject(ZebraListViewMap))
        return
    key := hwnd + 0
    if (key && ZebraListViewMap.HasKey(key))
        ZebraListViewMap.Delete(key)

    hasAny := false
    For k, v in ZebraListViewMap {
        hasAny := true
        break
    }
    if (!hasAny)
        OnMessage(0x004E, "WM_NOTIFY_ZebraLV", 0)
}

WM_NOTIFY_ZebraLV(wParam, lParam) {
    global ZebraListViewMap
    if (!IsObject(ZebraListViewMap))
        return
    hwndFrom := NumGet(lParam + 0, 0, "Ptr") + 0
    code     := NumGet(lParam + 0, A_PtrSize * 2, "Int")
    ; NM_CUSTOMDRAW (-12) かつ 登録済みの ListView
    if (ZebraListViewMap.HasKey(hwndFrom) && code = -12) {
        drawStage := NumGet(lParam + 0, A_PtrSize * 3, "UInt")
        if (drawStage = 0x1) ; CDDS_PREPAINT
            return 0x20      ; CDRF_NOTIFYITEMDRAW
        if (drawStage = 0x10001) { ; CDDS_ITEMPREPAINT
            rowIdx := NumGet(lParam + 0, (A_PtrSize = 8) ? 56 : 36, "UPtr")
            ; 奇数行を少し暗いダークグレー (#2E3444 -> BGR: 0x44342E) にする
            if (Mod(rowIdx, 2) = 1) {
                offBg := (A_PtrSize = 8) ? 84 : 52
                NumPut(0x44342E, lParam + 0, offBg, "UInt")
            }
            return 0x0 ; CDRF_DODEFAULT
        }
    }
}

; ==============================================================================
; ウィンドウ位置・サイズの復元用Showオプション生成関数
; ==============================================================================
GetWindowShowOpts(sectionKey, defaultW, defaultH) {
    global IniFile
    IniRead, posStr, %IniFile%, WindowPos, %sectionKey%, ERROR
    if (posStr = "ERROR" || posStr = "")
        return (defaultW > 0 ? "w" defaultW " " : "") . "h" defaultH

    parts := StrSplit(posStr, "|")
    ; 新形式 (PHYS|x|y|w|h) の場合は、まずデフォルトサイズで構築して ApplyWindowPos で物理配置する
    if (parts[1] = "PHYS")
        return (defaultW > 0 ? "w" defaultW " " : "") . "h" defaultH

    ; 旧形式 (x|y|w|h) からの移行互換用
    if (parts.Length() < 4)
        return (defaultW > 0 ? "w" defaultW " " : "") . "h" defaultH

    x := parts[1], y := parts[2], w := parts[3], h := parts[4]
    SysGet, vLeft, 76
    SysGet, vTop, 77
    SysGet, vWidth, 78
    SysGet, vHeight, 79

    if (x < vLeft - 50 || x > vLeft + vWidth - 50 || y < vTop || y > vTop + vHeight - 50)
        return "w" w " h" h

    return "x" x " y" y " w" w " h" h
}

; ==============================================================================
; 保存された物理ピクセル座標・サイズを SetWindowPos で正確に適用する関数
; （サブモニターへの移動時にDPIが変わっても2回適用でサイズズレを防止）
; ==============================================================================
ApplyWindowPos(guiName, sectionKey, lockSize := false) {
    global IniFile
    IniRead, posStr, %IniFile%, WindowPos, %sectionKey%, ERROR
    parts := StrSplit(posStr, "|")
    if (parts[1] != "PHYS" || parts.Length() < 5)
        return

    x := parts[2] + 0
    y := parts[3] + 0
    w := parts[4] + 0
    h := parts[5] + 0

    Gui, %guiName%:+LastFoundExist
    hwnd := WinExist()
    if (!hwnd)
        return

    ; 1. 保存された矩形が現在のいずれかのモニターと交差しているかチェック（MONITOR_DEFAULTTONULL = 0）
    VarSetCapacity(rc, 16, 0)
    NumPut(x,     rc, 0,  "Int")
    NumPut(y,     rc, 4,  "Int")
    NumPut(x + w, rc, 8,  "Int")
    NumPut(y + h, rc, 12, "Int")
    hMon := DllCall("MonitorFromRect", "Ptr", &rc, "UInt", 0, "Ptr")
    if (!hMon) {
        ; 外部モニターを外した等で画面外になっている場合：最寄りモニターの作業領域内に収める
        hMon := DllCall("MonitorFromRect", "Ptr", &rc, "UInt", 2, "Ptr") ; MONITOR_DEFAULTTONEAREST = 2
        VarSetCapacity(mi, 40, 0), NumPut(40, mi, 0, "UInt")
        if (DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", &mi)) {
            workL := NumGet(mi, 20, "Int"), workT := NumGet(mi, 24, "Int")
            workR := NumGet(mi, 28, "Int"), workB := NumGet(mi, 32, "Int")
            if (w > workR - workL)
                w := workR - workL
            if (h > workB - workT)
                h := workB - workT
            x := workL + ((workR - workL - w) // 2)
            y := workT + ((workB - workT - h) // 2)
        }
    }

    ; SWP_NOZORDER(0x0004) | SWP_NOACTIVATE(0x0010) | (lockSize ? SWP_NOSIZE(0x0001) : 0)
    flags := 0x0014 | (lockSize ? 0x0001 : 0)
    ; モニター跨ぎでDPIが変化するとWindowsが自動リサイズをかけるため、2回呼んで確定させる
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", flags)
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", flags)
}

GetStandardFieldsConfig() {
    confPath := DataDir "\standard_fields.conf"
    if FileExist(confPath)
        return "--config-location """ confPath """"

    sepLine := "-------------------------------------------------------------------------------------------------------------------------------------------%(a|)s"
    lines := "--output-na-placeholder """"`n--no-warnings`n"
           . "--print ""Input URL    : %(original_url)s""`n"
           . "--print ""Resolved URL : %(webpage_url)s""`n"
           . "--print ""%(formats_table)s""`n"
           . "--print """ sepLine """`n"
           . "--print ""Platform     : %(extractor_key)s""`n"
           . "--print ""Title        : %(fulltitle)s""`n"
           . "--print ""Upload Date  : %(upload_date>%Y-%m-%d)s""`n"
           . "--print ""Duration     : %(duration_string)s""`n"
           . "--print ""Views        : %(view_count)s (%(view_count)D)""`n"
           . "--print ""Likes        : %(like_count)s (%(like_count)D)""`n"
           . "--print ""Comments     : %(comment_count)s (%(comment_count)D)""`n"
           . "--print ""Uploader     : %(uploader)s""`n"
           . "--print ""Followers    : %(channel_follower_count)s (%(channel_follower_count)D)""`n"
           . "--print ""Uploader URL : %(uploader_url)s""`n"
           . "--print ""Channel URL  : %(channel_url)s""`n"
           . "--print ""Categories   : %(categories)l""`n"
           . "--print ""Tags         : %(tags)l""`n"
           . "--print """ sepLine """`n"
           . "--print """"`n"
           . "--print ""%(description)s"""

    FileAppend, %lines%, %confPath%,UTF-8-RAW
    return "--config-location """ confPath """"
}

GetAllFieldsConfig() {
    confPath := DataDir "\all_fields.conf"
    if FileExist(confPath)
        return "--config-location """ confPath """"

    raw := "%(formats_table)s _ "
         . "extractor_key extractor original_url webpage_url webpage_url_basename webpage_url_domain "
         . "id display_id fulltitle title upload_date timestamp epoch duration_string duration "
         . "view_count like_count comment_count uploader channel channel_follower_count "
         . "uploader_url channel_url uploader_id channel_id categories:l tags:l age_limit "
         . "live_status is_live was_live playable_in_embed availability media_type channel_is_verified "
         . "autonumber video_autonumber alt_title license creators:l creator release_timestamp "
         . "release_date release_year modified_timestamp modified_date location concurrent_view_count "
         . "dislike_count repost_count average_rating save_count start_time end_time n_entries "
         . "playlist_id playlist_title playlist playlist_count playlist_index playlist_autonumber "
         . "playlist_uploader playlist_uploader_id playlist_channel playlist_channel_id playlist_webpage_url "
         . "cast:l _ _ %(description)s _ _ _ "
         . "===Selected_Format_Details=== "
         . "filesize filesize_approx width height aspect_ratio tbr abr vbr asr fps "
         . "audio_channels stretched_ratio ext acodec vcodec container protocol language "
         . "dynamic_range format_id format format_note resolution url _ _ "
         . "===Series_/_Program_Info=== "
         . "series series_id season season_number season_id episode episode_number episode_id _ _ "
         . "===Music_/_Album_Info=== "
         . "track track_number track_id artists:l artist genres:l genre composers:l composer "
         . "album album_type album_artists:l album_artist disc_number _ _ "
         . "===filename=== %(filename)s _ _ "
         . "===urls=== %(urls)s _ _ "
         . "===thumbnails_table=== %(thumbnails_table)s _ _ "
         . "===subtitles_table=== %(subtitles_table)s"

    lines := "--output-na-placeholder """"`n--no-warnings`n"
    For _, v in StrSplit(raw, " ") {
        if (v = "_")
            lines .= "--print """"`n"
        else if RegExMatch(v, "^===(.+)===$", m)
            lines .= "--print ""=== " StrReplace(m1, "_", " ") " ===%(a|)s""`n"
        else if InStr(v, "%(")
            lines .= "--print """ v """`n"
        else {
            p := StrSplit(v, ":")
            lines .= "--print """ Format("{:-22}", p[1]) " : %(" p[1] ")" (p[2] ? p[2] : "s") """`n"
        }
    }

    FileAppend, % RTrim(lines, "`n"), %confPath%,UTF-8-RAW
    return "--config-location """ confPath """"
}

; ==============================================================================
; Video Info「Edit ▼」メニュー表示ハンドラ
; ==============================================================================
OnEditFieldsMenu:
    try Menu, FieldsEditMenu, DeleteAll
    Menu, FieldsEditMenu, Add, Edit Standard Fields (standard_fields.conf), OnSelectEditFields
    Menu, FieldsEditMenu, Add, Edit All Fields (all_fields.conf),           OnSelectEditFields
    ShowPopupMenuUnderCtrl("1", "BtnEditFields_TXT", "FieldsEditMenu")
return

OnSelectEditFields:
    if InStr(A_ThisMenuItem, "standard_fields.conf")
        ShowFieldsConfigEditor("standard")
    else
        ShowFieldsConfigEditor("all")
return

; 順番に関係なく key:value の中身が完全一致するか判定する関数
IsSameSortValues(str1, str2) {
    if (str1 = str2)
        return true
    arr1 := StrSplit(str1, ",")
    arr2 := StrSplit(str2, ",")
    if (arr1.Length() != arr2.Length())
        return false
    map := {}
    For _, v in arr1
        if (v != "")
            map[v] := true
    For _, v in arr2
        if (v != "" && !map.HasKey(v))
            return false
    return true
}

; ==============================================================================
; standard_fields.conf / all_fields.conf 専用編集サブGUI
; ==============================================================================
ShowFieldsConfigEditor(mode) {
    global
    CurrentFieldsMode := mode
    if (mode = "standard") {
        GetStandardFieldsConfig() ; 未生成なら生成
        CurrentFieldsPath := DataDir "\standard_fields.conf"
        winTitle := "Edit Standard Fields (standard_fields.conf)"
    } else {
        GetAllFieldsConfig() ; 未生成なら生成
        CurrentFieldsPath := DataDir "\all_fields.conf"
        winTitle := "Edit All Fields (all_fields.conf)"
    }

    FileRead, fileContent, *P65001 %CurrentFieldsPath%
	HideAllCustomTooltips()
    Gui, 1:+Disabled
    Gui, FieldsEdit:New, +Owner1 +Resize +MinSize550x350 +LabelFieldsEditGui, %winTitle%
    Gui, FieldsEdit:Color, 414756, 272C3A
    Gui, FieldsEdit:Font, s11 cE9EEF4, Consolas

    Gui, FieldsEdit:Add, Edit, vV_FieldsEdit_Box hwndH_sub_gui x15 y15 w850 h460 WantReturn HScroll, %fileContent%

    AddCustomBtn("BtnFldReset",  "x15 y485 w135 h34",  "FieldsEditReset",    "Reset Default", "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "FieldsEdit", "s12 w600")
    AddCustomBtn("BtnFldSave",   "x665 y485 w95 h34",  "FieldsEditSave",     "Save",          "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "FieldsEdit", "s12 w600")
    AddCustomBtn("BtnFldCancel", "x770 y485 w95 h34",  "FieldsEditGuiClose", "Cancel",        "808AA2", "FCFFF9", "8D96AC", "FCFFF8", "747D92", "E1E4DF", "565C6F", "969C9D", 1, 1, "FieldsEdit", "s12 w600")

    showOpts := GetWindowShowOpts("FieldsEdit", 880, 535)
    Gui, FieldsEdit:Show, %showOpts%
    ApplyWindowPos("FieldsEdit", "FieldsEdit")
    return

FieldsEditGuiSize:
    If (A_EventInfo = 1)
        return
    editW := A_GuiWidth - 30
    editH := A_GuiHeight - 75
    btnY  := A_GuiHeight - 48
    GuiControl, FieldsEdit:Move, V_FieldsEdit_Box, % "w" editW " h" editH
    MoveCustomBtn("BtnFldReset",  15, btnY)
    MoveCustomBtn("BtnFldSave",   A_GuiWidth - 215, btnY)
    MoveCustomBtn("BtnFldCancel", A_GuiWidth - 110, btnY)
return

FieldsEditReset:
    Gui, FieldsEdit:+OwnDialogs
    MsgBox, 52, Reset Default, Reset this configuration file to default?`nYour current changes will be overwritten.
    IfMsgBox, No
        return
    FileDelete, %CurrentFieldsPath%
    if (CurrentFieldsMode = "standard")
        GetStandardFieldsConfig()
    else
        GetAllFieldsConfig()
    FileRead, resetContent, *P65001 %CurrentFieldsPath%
    GuiControl, FieldsEdit:, V_FieldsEdit_Box, %resetContent%
return

FieldsEditSave:
    Gui, FieldsEdit:Submit, NoHide
    ; 改行コードをLF(`n)に統一してUTF-8(BOMなし)で保存
    saveText := StrReplace(V_FieldsEdit_Box, "`r`n", "`n")
    FileDelete, %CurrentFieldsPath%
    FileAppend, %saveText%, %CurrentFieldsPath%, UTF-8-RAW
    Gosub, FieldsEditGuiClose
return

FieldsEditGuiClose:
FieldsEditGuiEscape:
    SaveWindowPos("FieldsEdit", "FieldsEdit")
    CleanupGuiButtons("FieldsEdit") ; 
    Gui, 1:-Disabled
    Gui, FieldsEdit:Destroy
    Gui, 1:Show
return
}

BuildUrlMatchTooltip(tip) {
    global SiteRulesList
    GuiControlGet, curTemplate, 1:, V_filename_template
    if (curTemplate != "Custom (By Site)")
        return false

    urlList := Fu_extract_URL()
    if (urlList = "")
        return false

    validUrls := []
    Loop, Parse, urlList, `n, `r
    {
        u := Trim(A_LoopField)
        if (u != "")
            validUrls.Push(u)
    }
    if (validUrls.Length() = 0)
        return false

    guiName := tip.GuiName
    w := S_Val(800)
    borderColor := "80889F"
    bgColor     := "272C3A"

    Gui, %guiName%:New, +Owner1 -Caption +AlwaysOnTop +ToolWindow +E0x08000000
    Gui, %guiName%:Color, %bgColor%
    Gui, %guiName%:Margin, 0, 0

    Gui, %guiName%:Font, % S_Font("s11 bold cA5E7A5"), Segoe UI
    Gui, %guiName%:Add, Text, % "x" S_Val(14) " y" S_Val(10) " BackgroundTrans", Rule Matches

    curY := S_Val(38)
    maxDisplay := 12 ; 2段表示のため最大12件まで表示
    total := validUrls.Length()

    For idx, u in validUrls {
        if (idx > maxDisplay) {
            Gui, %guiName%:Font, % S_Font("s10 italic c9BA5B0"), Segoe UI
            Gui, %guiName%:Add, Text, % "x" S_Val(16) " y" curY " BackgroundTrans", % "... and " (total - maxDisplay) " more URL(s)"
            curY += S_Val(24)
            break
        }

        matchedLabel := ""
        matchedTpl   := ""
        isDefault    := false
        For _, rule in SiteRulesList {
            if (!rule.Enabled || rule.Pattern = "")
                continue
            if RegExMatch(u, "i)" . rule.Pattern) {
                matchedLabel := (Trim(rule.Note) != "") ? rule.Note : rule.Pattern
                matchedTpl   := rule.Template
                if (rule.Pattern = ".*")
                    isDefault := true
                break
            }
        }

        ; 長いURLは先頭50文字で省略表示
        dispUrl := (StrLen(u) > 50) ? SubStr(u, 1, 47) "..." : u

        if (matchedLabel != "" && !isDefault) {
            mark   := "✓ "
            col    := "A5E7A5" ; 個別ルール一致：緑
            desc   := matchedLabel
            tplStr := matchedTpl
        } else if (isDefault) {
            mark   := "• "
            col    := "E8F3FD" ; Default(.*)一致：水色
            desc   := matchedLabel " (Default)"
            tplStr := matchedTpl
        } else {
            mark   := "✕ "
            col    := "9BA5B0" ; 未一致：グレー
            desc   := "No Match (Fallback)"
            tplStr := "%(title).{LIMIT}s%(id& [{}]|)s"
        }

        ; 1段目：URL と 一致したルール名
        Gui, %guiName%:Font, % S_Font("s10 bold c" col), Segoe UI
        Gui, %guiName%:Add, Text, % "x" S_Val(16) " y" curY " w" S_Val(395) " BackgroundTrans", % mark . dispUrl

        Gui, %guiName%:Font, % S_Font("s10 bold c" col), Segoe UI
        Gui, %guiName%:Add, Text, % "x" S_Val(415) " y" curY " w" (w - S_Val(431)) " BackgroundTrans", % "→  " . desc
        curY += S_Val(21)

        ; 2段目：適用される出力テンプレート文字列
        dispTpl := (StrLen(tplStr) > 90) ? SubStr(tplStr, 1, 87) "..." : tplStr
        Gui, %guiName%:Font, % S_Font("s9.5 normal cC8D2E0"), Consolas
        Gui, %guiName%:Add, Text, % "x" S_Val(34) " y" curY " w" (w - S_Val(50)) " BackgroundTrans", % "Template: " . dispTpl
        curY += S_Val(24)
    }

    h := curY + S_Val(10)
    tip.W := w
    tip.H := h

    ; 1pxのカスタム枠線を描画
    Gui, %guiName%:Add, Progress, % "x0 y0 w" w " h1 Background" borderColor
    Gui, %guiName%:Add, Progress, % "x0 y" (h - 1) " w" w " h1 Background" borderColor
    Gui, %guiName%:Add, Progress, % "x0 y0 w1 h" h " Background" borderColor
    Gui, %guiName%:Add, Progress, % "x" (w - 1) " y0 w1 h" h " Background" borderColor

    Gui, 1:Default
    return true
}

; ==============================================================================
; Static(Text)コントロールのダブルクリック自動コピーを完全に無効化する関数
; ==============================================================================
global pStaticNoDblClkCb := 0

BlockDblClkCopy(hwnd) {
    global pStaticNoDblClkCb
    if (!pStaticNoDblClkCb)
        pStaticNoDblClkCb := RegisterCallback("StaticNoDblClkProc", "Fast")
    DllCall("comctl32\SetWindowSubclass", "Ptr", hwnd, "Ptr", pStaticNoDblClkCb, "Ptr", hwnd, "Ptr", 0)
}

StaticNoDblClkProc(hWnd, uMsg, wParam, lParam, uIdSubclass, dwRefData) {
    global pStaticNoDblClkCb
    ; WM_LBUTTONDBLCLK (0x0203) が来たら、通常の左クリック(WM_LBUTTONDOWN: 0x0201)に変換してOS標準のコピー処理を阻止
    if (uMsg = 0x0203) {
        uMsg := 0x0201
    } else if (uMsg = 0x0082) { ; WM_NCDESTROY（破棄時にサブクラス解除）
        ; ★登録時と同じポインタを渡して確実に解除する
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hWnd, "Ptr", pStaticNoDblClkCb, "Ptr", uIdSubclass)
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hWnd, "UInt", uMsg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

; テキストコントロールの実際の描画幅（px）を計測する関数
MeasureTextWidth(hwnd, text) {
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    hFont := DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr") ; WM_GETFONT
    hOldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr")
    VarSetCapacity(sz, 8, 0)
    DllCall("GetTextExtentPoint32W", "Ptr", hdc, "WStr", text, "Int", StrLen(text), "Ptr", &sz)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", hOldFont)
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
    return NumGet(sz, 0, "Int")
}

; 指定ファイル内にアイコンリソースが存在するか確認する関数
HasExeIcon(filePath) {
    if (filePath = "" || !FileExist(filePath))
        return false
    iconCount := DllCall("shell32\ExtractIconExW", "WStr", filePath, "Int", -1, "Ptr", 0, "Ptr", 0, "UInt", 0)
    return (iconCount > 0)
}

; ==============================================================================
; クォート外の全角スペース・全角ハイフンを半角へ補正する関数
; ==============================================================================
Fu_NormalizeCliChars(str) {
    if (str = "")
        return ""
    out := ""
    inQuote := false
    Loop, Parse, str
    {
        ch := A_LoopField
        if (ch = """") {
            inQuote := !inQuote
            out .= ch
        } else if (!inQuote) {
            if (ch = "　")
                out .= " "
            else if InStr("－ー―‐", ch) ; 全角マイナス・長音・ダッシュ・ハイフン
                out .= "-"
            else
                out .= ch
        } else {
            out .= ch
        }
    }
    return Trim(out, " `t`r`n")
}

; cmd.exeや一時ファイルを経由せず、exeの標準出力を直接取得する関数（高速・ウィンドウ非表示）
RunAndCaptureOutput(exePath, args) {
    ; 継承可能なパイプを作成するための SECURITY_ATTRIBUTES 構造体
    saSize := (A_PtrSize = 8) ? 24 : 12
    VarSetCapacity(sa, saSize, 0)
    NumPut(saSize, sa, 0, "UInt")
    NumPut(1, sa, (A_PtrSize = 8) ? 16 : 8, "Int") ; bInheritHandle = TRUE

    if !DllCall("CreatePipe", "Ptr*", hReadPipe, "Ptr*", hWritePipe, "Ptr", &sa, "UInt", 0)
        return ""
    DllCall("SetHandleInformation", "Ptr", hReadPipe, "UInt", 1, "UInt", 0) ; 読み取り側は継承しない

    ; STARTUPINFO の準備 (64bit / 32bit 両対応)
    siSize := (A_PtrSize = 8) ? 104 : 68
    VarSetCapacity(si, siSize, 0)
    NumPut(siSize, si, 0, "UInt")
    NumPut(0x00000101, si, (A_PtrSize = 8) ? 60 : 44, "UInt") ; STARTF_USESHOWWINDOW(0x1) | STARTF_USESTDHANDLES(0x100)
    NumPut(0, si, (A_PtrSize = 8) ? 64 : 48, "UShort")         ; wShowWindow = SW_HIDE (0)
    NumPut(hWritePipe, si, (A_PtrSize = 8) ? 88 : 60, "Ptr")   ; hStdOutput
    NumPut(hWritePipe, si, (A_PtrSize = 8) ? 96 : 64, "Ptr")   ; hStdError

    VarSetCapacity(pi, (A_PtrSize = 8) ? 24 : 16, 0)
    cmdLine := """" exePath """ " args

    ; bInheritHandles = TRUE (1), dwCreationFlags = CREATE_NO_WINDOW (0x08000000)
    ok := DllCall("CreateProcessW", "Ptr", 0, "WStr", cmdLine, "Ptr", 0, "Ptr", 0
                , "Int", 1, "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", &si, "Ptr", &pi)

    ; 親プロセス側の書き込みハンドルを即座に閉じる
    DllCall("CloseHandle", "Ptr", hWritePipe)

    if (!ok) {
        DllCall("CloseHandle", "Ptr", hReadPipe)
        return ""
    }

    DllCall("CloseHandle", "Ptr", NumGet(pi, 0, "Ptr"))         ; hProcess
    DllCall("CloseHandle", "Ptr", NumGet(pi, A_PtrSize, "Ptr")) ; hThread

    ; パイプから出力データを一括読み取り
    rawData := ""
    VarSetCapacity(buf, 4096, 0)
    while (DllCall("ReadFile", "Ptr", hReadPipe, "Ptr", &buf, "UInt", 4095, "UInt*", bytesRead, "Ptr", 0) && bytesRead > 0) {
        rawData .= StrGet(&buf, bytesRead, "UTF-8")
    }
    DllCall("CloseHandle", "Ptr", hReadPipe)

    return rawData
}

;書き込み判定関数
GetWritableDataDir() {
	testFile := A_ScriptDir "\~gawa_write_test.tmp"
	FileAppend, 1, %testFile%
	if !ErrorLevel {
		FileDelete, %testFile%
		return A_ScriptDir
	}
	appDataDir := A_AppData "\GAWA Downloader"
	if !FileExist(appDataDir)
		FileCreateDir, %appDataDir%
	return appDataDir
}

; Windows標準API (SHGetKnownFolderPath) で「ダウンロード」フォルダの正確なパスを取得する関数
GetWindowsDownloadsDir() {
    ; FOLDERID_Downloads = {374DE290-123F-4565-9164-39C4925E467B}
    VarSetCapacity(GUID, 16, 0)
    DllCall("ole32\CLSIDFromString", "WStr", "{374DE290-123F-4565-9164-39C4925E467B}", "Ptr", &GUID)

    pPath := 0
    hr := DllCall("shell32\SHGetKnownFolderPath", "Ptr", &GUID, "UInt", 0, "Ptr", 0, "Ptr*", pPath)
    if (hr = 0 && pPath != 0) {
        dlPath := StrGet(pPath, "UTF-16")
        DllCall("ole32\CoTaskMemFree", "Ptr", pPath) ; メモリ解放
        if (dlPath != "")
            return RTrim(dlPath, "\")
    }

    ; 万が一APIで取得できなかった場合のフォールバック
    EnvGet, userProfile, USERPROFILE
    return RTrim(userProfile, "\") "\Downloads"
}

; ==============================================================================
; 指定コントロールの直下にポップアップメニューを表示する関数（高DPI・右端揃え対応版）
; ==============================================================================
ShowPopupMenuUnderCtrl(guiName, ctrlVar, menuName, alignRight := false) {
    GuiControlGet, hCtrl, %guiName%:Hwnd, %ctrlVar%
    if (!hCtrl)
        return

    ; 物理スクリーン座標でコントロールの矩形（左・上・右・下）を取得
    VarSetCapacity(rc, 16, 0)
    DllCall("GetWindowRect", "Ptr", hCtrl, "Ptr", &rc)
    showY := NumGet(rc, 12, "Int") ; 下端 (Bottom)

    if (alignRight) {
        showX := NumGet(rc, 8, "Int") ; 右端 (Right)
        hMenu := MenuGetHandle(menuName)
        if (hMenu) {
            Gui, %guiName%:+LastFoundExist
            hOwner := WinExist()
            ; 0x0008 = TPM_RIGHTALIGN（指定したX座標がメニューの右端になる＝左側に開く）
            DllCall("TrackPopupMenuEx", "Ptr", hMenu, "UInt", 0x0008, "Int", showX, "Int", showY, "Ptr", hOwner, "Ptr", 0)
            return
        }
    }

    showX := NumGet(rc, 0, "Int") ; 左端 (Left)
    CoordMode, Menu, Screen
    Menu, %menuName%, Show, %showX%, %showY%
    CoordMode, Menu, Relative
}

; ==============================================================================
; 設定の保存 (IniWrite)
; ==============================================================================
SaveSettings:
Gui, 1:Submit, NoHide

;数値専用コンボボックスが半角数字（前後の空白除く）以外なら空にする
NumericCombos := {V_fragments: 1, V_aria2c_split: 1, V_title_limit: 1}
For ctrlVar in NumericCombos {
	If RegExMatch(%ctrlVar%, "^[\s　]*([0-9]+)[\s　]*$", m)
		%ctrlVar% := m1
	Else
		%ctrlVar% := ""
}

; 1. 各コントロールの現在の値・選択状態を保存
For index, ctrlVar in SaveControls {
	val := %ctrlVar%
	IniWrite, %val%, %IniFile%, Controls, %ctrlVar%
}

; 2. ComboBoxのドロップダウン履歴リストを保存（空行を除外し Chr(31) 区切りで保存）
sep := Chr(31)
For index, comboVar in HistoryCombos {
	GuiControlGet, hCombo, 1:Hwnd, %comboVar%
	ControlGet, listItems, List, , , ahk_id %hCombo%
	
	cleanList := ""
	Loop, Parse, listItems, `n, `r
	{
		if (A_LoopField != "")
			cleanList .= A_LoopField . sep
	}
	cleanList := RTrim(cleanList, sep)
	IniWrite, %cleanList%, %IniFile%, History, %comboVar%
}
return

; ==============================================================================
; 設定の読み込み (IniRead)
; ==============================================================================
LoadSettings:
If !FileExist(IniFile)
	return

; 1. ComboBoxのドロップダウン履歴リストを先に復元
sep := Chr(31)
For index, comboVar in HistoryCombos {
	IniRead, listItems, %IniFile%, History, %comboVar%, ERROR
	If (listItems != "ERROR" && listItems != "") {
		; Chr(31) を改行(`n)に戻してから登録（先頭に空選択用の `n を1つ付与）
		StringReplace, listItems, listItems, %sep%, `n, All
		GuiControl, 1:, %comboVar%, `n%listItems%
	}
}

; 2. 各コントロールの値を復元
For index, ctrlVar in SaveControls {
	IniRead, val, %IniFile%, Controls, %ctrlVar%, ERROR
	If (val = "ERROR")
		continue

	;Disable_〜 もGUIコントロールではなく直接変数へ代入する
	If (SubStr(ctrlVar, 1, 4) = "Opt_" || SubStr(ctrlVar, 1, 5) = "Path_" || SubStr(ctrlVar, 1, 8) = "Disable_" || ctrlVar = "MaxHistoryItems") {
		if (SubStr(ctrlVar, 1, 4) = "Opt_")
			%ctrlVar% := (val = 1) ? 1 : 0
		else
			%ctrlVar% := val
		continue
	}

	GuiControlGet, hCtrl, 1:Hwnd, %ctrlVar%
	WinGetClass, ctrlClass, ahk_id %hCtrl%

	If (ctrlClass = "ComboBox") {
		If (val = "") {
			GuiControl, 1:Choose, %ctrlVar%, 1
			GuiControl, 1:Text, %ctrlVar%,
		} Else {
			GuiControl, 1:ChooseString, %ctrlVar%, %val%
			If (ErrorLevel)
				GuiControl, 1:Text, %ctrlVar%, %val%
		}
	} Else {
		GuiControl, 1:, %ctrlVar%, %val%
	}
}

return
