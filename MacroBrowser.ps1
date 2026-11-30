$created=$false
$wake=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,'Local\PersonalMacroBrowser.Open')
$single=[Threading.Mutex]::new($true,'Local\PersonalMacroBrowser.Instance',[ref]$created)
if (-not $created) {
    [void]$wake.Set()
    $wake.Dispose()
    $single.Dispose()
    return
}
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$chromePaths = foreach ($root in @($env:LOCALAPPDATA, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
    if ($root) { Join-Path $root 'Google\Chrome\Application\chrome.exe' }
}
$chrome = $chromePaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
$folder = Join-Path $env:LOCALAPPDATA 'PersonalMacroBrowser'
$file = Join-Path $folder 'macros.json'
$macros = @()
if (Test-Path -LiteralPath $file) {
    $loaded = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -ne $loaded) { $macros = @($loaded) }
}

function New-Control($type, $label, $x, $y, $width, $height, $parent) {
    $control = New-Object "System.Windows.Forms.$type"
    $control.Text = $label
    $control.SetBounds($x, $y, $width, $height)
    $parent.Controls.Add($control)
    return $control
}

function Show-Error($message) {
    [void][Windows.Forms.MessageBox]::Show($form, $message, '매크로 브라우저')
}

function Convert-Address([string]$value) {
    $value = $value.Trim()
    if ($value -notmatch '^[a-z][a-z0-9+.-]*://') { $value = 'https://' + $value }
    $uri = $null
    if ($value -match '[\s"<>\\]' -or
        -not [Uri]::TryCreate($value, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -notin @('http','https') -or -not $uri.Host -or $uri.UserInfo) {
        throw "웹 주소를 확인해 주세요. $value"
    }
    return $uri.AbsoluteUri
}

function Open-Private($addresses) {
    try {
        if (-not $chrome) { throw 'Chrome을 찾을 수 없습니다. Google Chrome 설치 후 다시 실행해 주세요.' }
        $urls = foreach ($address in $addresses) { '"' + (Convert-Address $address) + '"' }
        $arguments = (@('--incognito') + $urls) -join ' '
        Start-Process -FilePath $chrome -ArgumentList $arguments
    } catch { Show-Error $_.Exception.Message }
}

function Save-Macros($next) {
    [void][IO.Directory]::CreateDirectory($folder)
    $temp = Join-Path $folder ([Guid]::NewGuid().ToString() + '.tmp')
    try {
        $json = ConvertTo-Json -InputObject @($next) -Depth 4
        [IO.File]::WriteAllText($temp, $json, (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($file)) { [IO.File]::Replace($temp, $file, "$file.bak") }
        else { [IO.File]::Move($temp, $file) }
        $script:macros = @($next)
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

$form = New-Object Windows.Forms.Form
$form.Text = '개인 매크로 브라우저'
$form.ClientSize = New-Object Drawing.Size(620, 405)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.AutoScaleMode = 'Dpi'
$form.Font = New-Object Drawing.Font('Malgun Gothic', 10)

$form.BackColor = '#F1F5F4'
$form.ForeColor = '#163C38'
function Style-Button($control, $background, $foreground) {
    $control.FlatStyle = 'Flat'
    $control.FlatAppearance.BorderSize = 0
    $control.BackColor = $background
    $control.ForeColor = $foreground
    $control.Cursor = 'Hand'
}
$header = New-Control Panel '' 0 0 720 131 $form
$header.BackColor = '#153E39'
$title = New-Control Label '매크로 브라우저' 24 18 400 40 $header
$title.Font = New-Object Drawing.Font('Malgun Gothic', 18, [Drawing.FontStyle]::Bold)
$title.ForeColor = 'White'
$private = New-Control Button '시작 화면 열기' 560 19 136 35 $header
Style-Button $private '#28564F' 'White'
$addressBox = New-Control TextBox '' 24 78 531 29 $header
$addressBox.AccessibleName = '웹 주소'
$open = New-Control Button '주소 열기' 568 73 128 38 $header
Style-Button $open '#A8E6C9' '#10382E'
$heading = New-Control Label '내 매크로' 24 156 300 38 $form
$heading.Font = New-Object Drawing.Font('Malgun Gothic', 15, [Drawing.FontStyle]::Bold)
$add = New-Control Button '+  매크로 등록' 552 151 144 38 $form
Style-Button $add '#186751' 'White'
$panel = New-Control FlowLayoutPanel '' 20 206 680 265 $form
$panel.AutoScroll = $true
$tip = New-Object Windows.Forms.ToolTip
$hint = New-Control Label '아이콘을 오른쪽 클릭하면 수정하거나 삭제할 수 있습니다.' 24 482 670 27 $form
$hint.ForeColor = '#50645D'
$icons = @('자동 · 첫 글자','★  즐겨찾는 작업','◆  업무','●  개인','▲  투자','♫  음악','☀  일상')
$symbols = @('', '★','◆','●','▲','♫','☀')
$palette = @('#226E5B','#82542B','#486994','#875876','#456B43','#675499')
function New-MacroImage($name, $choice) {
    $first = [Globalization.StringInfo]::GetNextTextElement($name)
    $glyph = $first
    if ($choice -gt 0 -and $choice -lt $symbols.Count) { $glyph = $symbols[$choice] }
    $color = $palette[([int][char]$name[0]) % $palette.Count]
    $bitmap = New-Object Drawing.Bitmap(19,19)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $brush = New-Object Drawing.SolidBrush([Drawing.ColorTranslator]::FromHtml($color))
    $font = New-Object Drawing.Font('Malgun Gothic',8,[Drawing.FontStyle]::Bold)
    $fmt = New-Object Drawing.StringFormat
    try {
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.TextRenderingHint = 'AntiAliasGridFit'
        $graphics.FillEllipse($brush,0,0,18,18)
        $fmt.Alignment = 'Center'
        $fmt.LineAlignment = 'Center'
        $bounds = New-Object Drawing.RectangleF(0,0,19,19)
        $graphics.DrawString($glyph,$font,[Drawing.Brushes]::White,$bounds,$fmt)
    } finally { $fmt.Dispose(); $font.Dispose(); $brush.Dispose(); $graphics.Dispose() }
    return $bitmap
}

function Edit-Macro([int]$index) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = '매크로 버튼 설정'
    $dialog.ClientSize = New-Object Drawing.Size(480, 385)
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = $form.Font
    [void](New-Control Label '버튼 이름' 16 14 448 24 $dialog)
    $nameBox = New-Control TextBox '' 16 41 448 28 $dialog
    $nameBox.MaxLength = 35
    [void](New-Control Label '웹 주소를 한 줄에 하나씩 입력하세요.' 16 83 448 24 $dialog)
    $urlsBox = New-Control TextBox '' 16 110 448 142 $dialog
    $urlsBox.Multiline = $true
    $urlsBox.ScrollBars = 'Vertical'
    if ($index -ge 0) {
        $nameBox.Text = $macros[$index].Name
        $urlsBox.Lines = [string[]]$macros[$index].Urls
    }
    $dialog.BackColor = '#F1F5F4'
    [void](New-Control Label '아이콘' 16 263 70 25 $dialog)
    $picker = New-Control ComboBox '' 93 261 370 33 $dialog
    $picker.DropDownStyle = 'DropDownList'
    $picker.Items.AddRange([object[]]$icons)
    $picker.SelectedIndex = 0
    if ($index -ge 0) {
        $choice = [int]$macros[$index].Icon
        if ($choice -ge 0 -and $choice -lt $icons.Count) { $picker.SelectedIndex = $choice }
    }
    $save = New-Control Button '저장' 364 330 100 30 $dialog
    $save.DialogResult = 'OK'
    $cancel = New-Control Button '취소' 252 330 100 30 $dialog
    $cancel.DialogResult = 'Cancel'
    $dialog.CancelButton = $cancel
    try {
        while ($dialog.ShowDialog($form) -eq 'OK') {
            try {
                $name = $nameBox.Text.Trim()
                if (-not $name) { throw '버튼 이름을 입력해 주세요.' }
                $urls = @($urlsBox.Lines | Where-Object { $_.Trim() } | ForEach-Object { Convert-Address $_ })
                if (-not $urls.Count) { throw '웹 주소를 하나 이상 입력해 주세요.' }
                if (($urls -join ' ').Length -gt 24000) { throw '주소가 너무 깁니다. 버튼을 두 개로 나눠 주세요.' }
                $entry = [pscustomobject]@{ Name = $name; Urls = $urls; Icon = $picker.SelectedIndex }
                $next = @($macros)
                if ($index -ge 0) { $next[$index] = $entry }
                else { $next += $entry }
                Save-Macros $next
                Render-Macros
                break
            } catch { Show-Error $_.Exception.Message }
        }
    } finally { $dialog.Dispose() }
}

function Render-Macros {
    foreach ($old in @($panel.Controls)) {
        if ($old.ContextMenuStrip) { $old.ContextMenuStrip.Dispose() }
        if ($old -is [Windows.Forms.Button] -and $old.Image) { $old.Image.Dispose() }
        $old.Dispose()
    }
    if (-not $macros.Count) {
        [void](New-Control Label '자주 쓰는 사이트를 매크로로 등록해 보세요.' 0 0 460 44 $panel)
    }
    for ($i = 0; $i -lt $macros.Count; $i++) {
        $button = New-Control Button $macros[$i].Name 0 0 100 32 $panel
        Style-Button $button 'White' '#203932'
        $button.Margin = New-Object Windows.Forms.Padding(2,2,3,2)
        $button.FlatAppearance.MouseOverBackColor = '#DEEEE6'
        $button.TextImageRelation = 'ImageBeforeText'
        $button.Image = New-MacroImage $macros[$i].Name ([int]$macros[$i].Icon)
        $width = [Windows.Forms.TextRenderer]::MeasureText($button.Text,$button.Font).Width
        $button.Width = [Math]::Min(155,[Math]::Max(56,$width + 32))
        $button.AutoEllipsis = $true
        $tip.SetToolTip($button, ($button.Text + [Environment]::NewLine + ($macros[$i].Urls -join [Environment]::NewLine)))
        $button.UseMnemonic = $false
        $button.Tag = $i
        $button.Add_Click({ param($sender, $eventArgs) Open-Private $macros[$sender.Tag].Urls })
        $menu = New-Object Windows.Forms.ContextMenuStrip
        $edit = $menu.Items.Add('수정')
        $edit.Tag = $i
        $edit.Add_Click({ param($sender, $eventArgs) Edit-Macro $sender.Tag })
        $remove = $menu.Items.Add('삭제')
        $remove.Tag = $i
        $remove.Add_Click({
            param($sender, $eventArgs)
            $index = $sender.Tag
            if ([Windows.Forms.MessageBox]::Show($form, '이 매크로 버튼을 삭제할까요?', '버튼 삭제', 'YesNo') -eq 'Yes') {
                try {
                    $next = @(for ($j = 0; $j -lt $macros.Count; $j++) {
                        if ($j -ne $index) { $macros[$j] }
                    })
                    Save-Macros $next
                    Render-Macros
                } catch { Show-Error $_.Exception.Message }
            }
        })
        $button.ContextMenuStrip = $menu
    }
}

Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.Windows.Forms;
using System.Runtime.InteropServices;
public class PhrasePalette : Form {
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get { var cp = base.CreateParams; cp.ExStyle |= 0x08000000; return cp; }
    }
    public TextBox SearchBox { get; set; }
    public IntPtr PreviousWindow { get; private set; }
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x21) {
            bool editing = SearchBox != null && SearchBox.RectangleToScreen(SearchBox.ClientRectangle).Contains(Cursor.Position);
            if (editing && GetForegroundWindow() != Handle) PreviousWindow = GetForegroundWindow();
            m.Result = (IntPtr)(editing ? 1 : 3);
            return;
        }
        base.WndProc(ref m);
    }
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
'@
$phraseFile = Join-Path $folder 'phrases.json'
$phrases = @()
$phraseWindow = $null

function Save-Phrases($next) {
    [void][IO.Directory]::CreateDirectory($folder)
    $tmp = Join-Path $folder ([Guid]::NewGuid().ToString()+'.tmp')
    try {
        [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject @($next) -Depth 3))
        if ([IO.File]::Exists($phraseFile)) { [IO.File]::Replace($tmp,$phraseFile,"$phraseFile.bak") }
        else { [IO.File]::Move($tmp,$phraseFile) }
        $script:phrases = @($next)
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}

function Edit-Phrase([int]$index) {
    $editor = New-Object Windows.Forms.Form
    $editor.Text = '입력 문구 편집'
    $editor.Font = $form.Font
    $editor.ClientSize = New-Object Drawing.Size(440,320)
    $editor.StartPosition = 'CenterParent'
    $editor.FormBorderStyle = 'FixedDialog'
    $editor.TopMost = $true
    [void](New-Control Label '버튼 이름' 18 15 400 25 $editor)
    $labelBox = New-Control TextBox '' 18 42 404 28 $editor
    [void](New-Control Label '입력할 문구' 18 86 400 25 $editor)
    $bodyBox = New-Control TextBox '' 18 114 404 133 $editor
    $bodyBox.Multiline = $true
    $bodyBox.ScrollBars = 'Vertical'
    $bodyBox.AcceptsReturn = $true
    if ($index -ge 0) {
        $labelBox.Text = $phrases[$index].Name
        $bodyBox.Text = $phrases[$index].Text
    }
    $savePhrase = New-Control Button '저장' 324 266 98 36 $editor
    Style-Button $savePhrase '#186751' 'White'
    $savePhrase.DialogResult = 'OK'
    $cancelPhrase = New-Control Button '취소' 213 266 98 36 $editor
    $cancelPhrase.DialogResult = 'Cancel'
    $editor.CancelButton = $cancelPhrase
    try {
        while ($editor.ShowDialog($phraseWindow) -eq 'OK') {
            if (-not $labelBox.Text.Trim() -or -not $bodyBox.Text.Length) {
                [void][Windows.Forms.MessageBox]::Show($phraseWindow,'이름과 문구를 모두 입력하세요.')
                continue
            }
            $next = @($phrases)
            $item = [pscustomobject]@{ Name=$labelBox.Text.Trim(); Text=$bodyBox.Text }
            if ($index -lt 0) { $next += $item } else { $next[$index] = $item }
            Save-Phrases $next
            Render-Phrases
            break
        }
    } catch { [void][Windows.Forms.MessageBox]::Show($phraseWindow,$_.Exception.Message) }
    finally { $editor.Dispose() }
}

function Render-Phrases {
    foreach ($old in @($phraseList.Controls)) {
        if ($old.ContextMenuStrip) { $old.ContextMenuStrip.Dispose() }
        $old.Dispose()
    }
    for ($i=0; $i -lt $phrases.Count; $i++) {
        # Labels support clicks without asking Windows for keyboard focus.
        $term = $phraseSearch.Text.Trim()
        if ($term.Length -and $phrases[$i].Name.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0 -and $phrases[$i].Text.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $tile = New-Control Label $phrases[$i].Name 0 0 263 42 $phraseList
        $tile.TextAlign = 'MiddleLeft'
        $tile.Padding = New-Object Windows.Forms.Padding(12,0,6,0)
        $tile.AutoEllipsis = $true
        $tile.UseMnemonic = $false
        $tile.BackColor = 'White'
        $tile.ForeColor = '#163C38'
        $tile.Cursor = 'Hand'
        $tile.Tag = $i
        $tile.Add_MouseClick({
            param($sender,$e)
            if ($e.Button -ne 'Left') { return }
            try {
                $target = [PhrasePalette]::GetForegroundWindow()
                if ($target -eq $phraseWindow.Handle -and $phraseWindow.PreviousWindow -ne [IntPtr]::Zero) {
                    $target = $phraseWindow.PreviousWindow
                    if (-not [PhrasePalette]::SetForegroundWindow($target) -or [PhrasePalette]::GetForegroundWindow() -ne $target) { throw '입력할 칸을 선택한 뒤 문구를 클릭하세요.' }
                }
                if ($target -eq [IntPtr]::Zero -or $target -eq $phraseWindow.Handle) { throw '먼저 입력할 칸을 클릭하세요.' }
                $data = New-Object Windows.Forms.DataObject
                $data.SetText([string]$phrases[$sender.Tag].Text,[Windows.Forms.TextDataFormat]::UnicodeText)
                [Windows.Forms.Clipboard]::SetDataObject($data,$true,5,30)
                if ([PhrasePalette]::GetForegroundWindow() -ne $target) { throw '입력할 칸을 다시 선택하세요.' }
                [Windows.Forms.SendKeys]::SendWait('^v')
                $phraseStatus.Text = '붙여넣기 요청 · '+$sender.Text
            } catch { $phraseStatus.Text = $_.Exception.Message }
        })
        $menu = New-Object Windows.Forms.ContextMenuStrip
        $editItem=$menu.Items.Add('수정')
        $editItem.Tag=$i
        $editItem.Add_Click({param($sender,$e) Edit-Phrase $sender.Tag})
        $deleteItem=$menu.Items.Add('삭제')
        $deleteItem.Tag=$i
        $deleteItem.Add_Click({
            param($sender,$e)
            $index=$sender.Tag
            if ([Windows.Forms.MessageBox]::Show($phraseWindow,'이 문구를 삭제할까요?','문구 삭제','YesNo') -eq 'Yes') {
                try {
                    $next=@(for ($j=0;$j -lt $phrases.Count;$j++) {if ($j -ne $index) {$phrases[$j]}})
                    Save-Phrases $next
                    Render-Phrases
                } catch { $phraseStatus.Text=$_.Exception.Message }
            }
        })
        $tile.ContextMenuStrip=$menu
    }
    $count = $phraseList.Controls.Count
    if ($phraseSearch.Text.Trim()) {
        $phraseStatus.Text = "검색 결과 $count개 / 전체 $($phrases.Count)개"
    } else { $phraseStatus.Text = "전체 $($phrases.Count)개 · 입력할 칸을 선택한 뒤 문구를 클릭하세요." }
}
function Open-Palette {
    if ($phraseWindow -and -not $phraseWindow.IsDisposed) { $phraseWindow.Show(); return }
    try {
        if ([IO.File]::Exists($phraseFile)) {
            $items = ConvertFrom-Json ([IO.File]::ReadAllText($phraseFile))
            $script:phrases = @($items | Where-Object { $_ })
        }
    } catch { Show-Error $_.Exception.Message; return }
    $script:phraseWindow = New-Object PhrasePalette
    $phraseWindow.Text = '자동 입력 팔레트'
    $phraseWindow.Font = $form.Font
    $phraseWindow.BackColor = '#F1F5F4'
    $phraseWindow.ClientSize = New-Object Drawing.Size(310,425)
    $phraseWindow.FormBorderStyle = 'FixedToolWindow'
    $phraseWindow.TopMost = $true
    $phraseWindow.ShowInTaskbar = $false
    $phraseWindow.StartPosition = 'Manual'
    $area = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $phraseWindow.Location = New-Object Drawing.Point(([Math]::Max($area.Left,$area.Right-$phraseWindow.Width-18)),($area.Top+30))
    $newPhrase = New-Control Button '+  문구 등록' 15 14 278 37 $phraseWindow
    Style-Button $newPhrase '#186751' 'White'
    $newPhrase.Add_Click({ Edit-Phrase -1 })
    [void](New-Control Label '찾기' 15 69 40 25 $phraseWindow)
    $script:phraseSearch = New-Control TextBox '' 58 65 168 29 $phraseWindow
    $phraseSearch.AccessibleName = '이름 또는 문구 내용 찾기'
    $phraseWindow.SearchBox = $phraseSearch
    $clear = New-Control Button '지우기' 232 62 62 32 $phraseWindow
    $clear.Add_Click({ $phraseSearch.Clear() })
    $phraseSearch.Add_KeyDown({param($sender,$e) if ($e.KeyCode -eq 'Escape') { $sender.Clear(); $e.SuppressKeyPress=$true }})
    $script:phraseList = New-Control FlowLayoutPanel '' 12 110 286 250 $phraseWindow
    $phraseList.AutoScroll = $true
    $phraseList.WrapContents = $false
    $phraseList.FlowDirection = 'TopDown'
    $script:phraseStatus = New-Control Label '입력칸 선택 후 문구를 클릭하세요. 우클릭으로 수정·삭제할 수 있습니다.' 15 370 279 50 $phraseWindow
    $phraseSearch.Add_TextChanged({ Render-Phrases })
    Render-Phrases
    $phraseWindow.Show()
}
$paletteButton = New-Control Button '자동 입력 팔레트' 386 151 155 38 $form
Style-Button $paletteButton '#DCE7E2' '#214A40'
$paletteButton.Add_Click({ Open-Palette })

$add.Add_Click({ Edit-Macro -1 })
function Open-Home {
    try {
        if (-not $chrome) { throw 'Chrome을 찾을 수 없습니다.' }
        $homeDir = Join-Path $folder 'StartPage'
        [void][IO.Directory]::CreateDirectory($homeDir)
        $startPage = Join-Path $homeDir 'index.html'
        $html = @'
<!doctype html><html lang="ko"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>나의 시작 화면</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#edf3ed;color:#173e35;font:16px "Malgun Gothic",system-ui,sans-serif}main{max-width:1000px;margin:6vh auto;padding:20px}header{background:linear-gradient(105deg,#103d38,#286954);color:white;padding:32px;border-radius:18px;display:flex;align-items:center;justify-content:space-between;gap:22px;flex-wrap:wrap}time{display:block;font:600 clamp(42px,7vw,76px)/1.1 system-ui;font-variant-numeric:tabular-nums}small{color:#527268}header small{color:#c8e5d6}h1,h2,p{margin:0 0 10px}h1,h2{font-size:20px}article{padding:24px;background:white;border-radius:15px}section{display:grid;grid-template-columns:minmax(250px,1fr) 1.8fr;gap:16px;margin-top:16px}a{color:inherit;text-decoration:none}a:hover{text-decoration:underline}nav{display:flex;align-items:center;justify-content:space-between}button{background:#edf4ef;color:#174f3d;border:0;border-radius:8px;padding:7px 12px;cursor:pointer}#grid{display:grid;grid-template-columns:repeat(7,1fr);text-align:center;gap:3px}#grid span{padding:5px 1px}.today{background:#17644d;color:white;border-radius:6px}ul{padding:0;list-style:none;margin:10px 0}li{padding:8px 0;border-bottom:1px solid #e6eee7}.chips{display:flex;flex-wrap:wrap;gap:6px}.chips a{background:white;padding:5px 10px;border-radius:7px;font-size:14px}.chips:not(:empty){margin-top:16px}@media(max-width:680px){section{grid-template-columns:1fr}main{margin:0}}
</style>
<main><header><div><small>한국 시간</small><time id="clock"></time><div id="dateText"></div></div><div><h1>울주군 웅촌 날씨</h1><p id="weather">날씨를 불러오는 중…</p><small id="weatherTime"></small> <small><a href="https://open-meteo.com/">Open-Meteo</a></small></div></header>
<div class="chips" id="links"></div>
<section><article><nav><button id="prev" aria-label="이전 달">‹</button><h2 id="month"></h2><button id="next" aria-label="다음 달">›</button></nav><div id="grid"></div></article><article><h2><a href="https://www.yna.co.kr/">연합뉴스 최신기사</a></h2><small id="newsTime">기사를 불러오는 중…</small><ul id="headlines"></ul></article></section></main>
<script>
const el=id=>document.getElementById(id),kst=new Intl.DateTimeFormat('ko-KR',{timeZone:'Asia/Seoul',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'});let offset=0,last='';
function tick(){const now=new Date(),d=new Date(+now+9*3600000),y=d.getUTCFullYear(),m=d.getUTCMonth(),n=d.getUTCDate();el('clock').textContent=kst.format(now);el('dateText').textContent=now.toLocaleDateString('ko-KR',{timeZone:'Asia/Seoul',dateStyle:'full'});const key=[y,m,n,offset].join('/');if(last===key)return;last=key;const first=new Date(Date.UTC(y,m+offset,1)),days=new Date(Date.UTC(y,m+offset+1,0)).getUTCDate();el('month').textContent=first.getUTCFullYear()+'년 '+(first.getUTCMonth()+1)+'월';const g=el('grid');g.replaceChildren();function cell(t,active){const s=document.createElement('span');s.textContent=t;if(active)s.className='today';g.append(s)}for(const w of '일월화수목금토')cell(w);for(let i=0;i<first.getUTCDay();i++)cell('');for(let i=1;i<=days;i++)cell(i,offset===0&&i===n)}
el('prev').onclick=()=>{offset--;tick()};el('next').onclick=()=>{offset++;tick()};tick();setInterval(tick,1000);
async function forecast(){try{const r=await fetch('https://api.open-meteo.com/v1/forecast?latitude=35.46&longitude=129.21&current=temperature_2m,weather_code&daily=temperature_2m_min,temperature_2m_max&forecast_days=1&timezone=Asia%2FSeoul',{signal:AbortSignal.timeout(12000)});if(!r.ok)throw Error();const {current:c,daily:d}=await r.json(),v=c.weather_code;const sky=v===0?'맑음':v<=2?'구름 조금':v===3?'흐림':v<=48?'안개':v<=57?'이슬비':v<=67?'비':v<=77?'눈':v<=82?'소나기':v<=86?'눈 소나기':'뇌우';el('weather').textContent=sky+' · '+c.temperature_2m+'°C　최저 '+d.temperature_2m_min[0]+'° / 최고 '+d.temperature_2m_max[0]+'°';el('weatherTime').textContent=c.time.replace('T',' ')+' 기준'}catch{el('weatherTime').textContent='날씨 갱신 실패';if(el('weather').textContent.includes('불러오는'))el('weather').textContent='날씨를 가져올 수 없습니다.'}}
forecast();setInterval(forecast,900000);
function anchor(name,url){try{const u=new URL(url);if(!['https:','http:'].includes(u.protocol))return null;const a=document.createElement('a');a.href=u.href;a.textContent=name;return a}catch{return null}}
function showNews(data){el('newsTime').textContent=data.time+' 갱신';el('headlines').replaceChildren();for(const x of data.items){const a=anchor(x.name,x.url);if(!a)continue;const li=document.createElement('li');li.append(a);el('headlines').append(li)}}
function readNews(){const s=document.createElement('script');s.src='headlines.js?t='+Date.now();s.onload=()=>s.remove();s.onerror=()=>{el('newsTime').textContent='뉴스를 기다리는 중 · 제목을 누르면 연합뉴스로 이동합니다.';s.remove()};document.head.append(s)}
readNews();setInterval(readNews,15000);
</script><script src="shortcuts.js"></script></html>

'@
        [IO.File]::WriteAllText($startPage,$html)
        $links = @(foreach ($entry in $macros) {
            foreach ($url in $entry.Urls) {
                $label = $entry.Name
                if ($entry.Urls.Count -gt 1) { $label += ' · '+([Uri]$url).Host }
                @{name=$label;url=$url}
            }
        })
        $json = ConvertTo-Json -Compress -InputObject $links
        [IO.File]::WriteAllText((Join-Path $homeDir 'shortcuts.js'),"for(const x of $json){const a=anchor(x.name,x.url);if(a)el('links').append(a);}")
        Start-NewsRefresh
        Start-Process -FilePath $chrome -ArgumentList ('--incognito "'+([Uri]$startPage).AbsoluteUri+'"')
    } catch { Show-Error $_.Exception.Message }
}
function Start-NewsRefresh {
    if ($script:newsJob) {
        if ($script:newsJob.State -in @('Running','NotStarted')) { return }
        Remove-Job $script:newsJob -Force
    }
    $dest = Join-Path (Join-Path $folder 'StartPage') 'headlines.js'
    $script:newsJob = Start-Job -ArgumentList $dest -ScriptBlock {
        param($dest)
        $ErrorActionPreference='Stop'
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $wc=New-Object Net.WebClient
        $wc.Encoding=[Text.Encoding]::UTF8
        try { $xml=New-Object Xml.XmlDocument; $xml.XmlResolver=$null; $xml.LoadXml($wc.DownloadString('https://www.yna.co.kr/rss/news.xml')) } finally { $wc.Dispose() }
        $items=@(foreach ($node in ($xml.SelectNodes('/rss/channel/item') | Select-Object -First 6)) {
            $url=$node.SelectSingleNode('link').InnerText
            if ($url -match '^https?://([a-z0-9-]+\.)*yna\.co\.kr/') { @{name=$node.SelectSingleNode('title').InnerText;url=$url} }
        })
        if (!$items.Count) {return}
        $data=@{time=[DateTime]::UtcNow.AddHours(9).ToString('MM-dd HH:mm');items=$items} | ConvertTo-Json -Depth 4 -Compress
        $tmp=$dest+'.'+[Guid]::NewGuid()+'.tmp'
        try {
            [IO.File]::WriteAllText($tmp,"showNews($data);")
            if ([IO.File]::Exists($dest)) {[IO.File]::Replace($tmp,$dest,"$dest.bak")} else {[IO.File]::Move($tmp,$dest)}
        } finally {if ([IO.File]::Exists($tmp)) {[IO.File]::Delete($tmp)}}
    }
}
$newsTimer = New-Object Windows.Forms.Timer
$newsTimer.Interval=600000
$newsTimer.Add_Tick({Start-NewsRefresh})

$private.Add_Click({ Open-Home })
$open.Add_Click({ if ($addressBox.Text.Trim()) { Open-Private @($addressBox.Text) } })
$form.AcceptButton = $open
Render-Macros
$installedVersion = [version]'1.6.0'
$appPath = $PSCommandPath
$baseUrl = 'https://raw.githubusercontent.com/jsanghwan-rgb/personal-macro-browser/main'
$updateButton = New-Control Button '업데이트 확인' 552 522 144 35 $form
$status = New-Control Label '버전 1.6.0' 24 526 518 48 $form
$form.ClientSize = New-Object Drawing.Size(720, 579)

Style-Button $updateButton '#DCE7E2' '#214A40'
function Check-Update {
    $updateButton.Enabled = $false
    $status.Text = '새 버전 확인 중…'
    $status.Refresh()
    $tempPath = Join-Path $PSScriptRoot ([Guid]::NewGuid().ToString() + '.tmp')
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $manifest = Invoke-RestMethod -Uri "$baseUrl/update.json" -TimeoutSec 8
        $latest = [version]$manifest.version
        if ($latest -le $installedVersion) {
            $status.Text = "최신 버전입니다. ($installedVersion)"
            return
        }
        if ($manifest.sha256 -notmatch '^[0-9a-f]{64}$') { throw '배포 정보 오류' }
        Invoke-WebRequest -UseBasicParsing -Uri "$baseUrl/MacroBrowser.ps1" -OutFile $tempPath -TimeoutSec 20
        if ((Get-FileHash -LiteralPath $tempPath).Hash -ne $manifest.sha256) { throw '파일 검증 실패' }
        $parseErrors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($tempPath, [ref]$null, [ref]$parseErrors)
        if ($parseErrors.Count) { throw '업데이트 파일 구문 오류' }
        [IO.File]::Replace($tempPath, $appPath, "$appPath.bak")
        $status.Text = "버전 $latest 설치 완료. 다음 실행부터 적용됩니다."
        $script:updateInstalled = $true
    } catch {
        $status.Text = "업데이트 확인 실패 · $($_.Exception.Message)"
    } finally {
        if ([IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) }
        $updateButton.Enabled = -not $script:updateInstalled
    }
}
$updateButton.Add_Click({ Check-Update })
$context = New-Object Windows.Forms.ApplicationContext
$tray = New-Object Windows.Forms.NotifyIcon
$tray.Icon = [Drawing.SystemIcons]::Application
$tray.Text = '개인 매크로 브라우저'
$trayMenu = New-Object Windows.Forms.ContextMenuStrip
$trayMenu.Items.Add('시작 화면 열기').Add_Click({ Open-Home })
$trayMenu.Items.Add('자동 입력 팔레트').Add_Click({ Open-Palette })
$trayMenu.Items.Add('매크로 관리').Add_Click({ $form.Show(); $form.Activate() })
$trayMenu.Items.Add('업데이트 확인').Add_Click({
    Check-Update
    $tray.ShowBalloonTip(3000,'개인 매크로 브라우저',$status.Text,[Windows.Forms.ToolTipIcon]::Info)
})
$trayMenu.Items.Add('종료').Add_Click({ $context.ExitThread() })
$tray.ContextMenuStrip = $trayMenu
$tray.Add_DoubleClick({ Open-Home })
$form.Add_FormClosing({
    param($sender,$argsClose)
    if ($argsClose.CloseReason -eq 'UserClosing') {
        $argsClose.Cancel=$true
        $sender.Hide()
    }
})
$wakeTimer = New-Object Windows.Forms.Timer
$wakeTimer.Interval=300
$wakeTimer.Add_Tick({
    if ($wake.WaitOne(0)) {
        if ($script:updateInstalled) { $script:restartRequested=$true; $context.ExitThread() }
        else { Open-Home }
    }
})
try {
    $tray.Visible=$true
    Open-Home
    $newsTimer.Start()
    $wakeTimer.Start()
    Check-Update
    [Windows.Forms.Application]::Run($context)
} finally {
    $wakeTimer.Dispose()
    $newsTimer.Dispose()
    $tray.Visible=$false
    $tray.Dispose()
    $trayMenu.Dispose()
    if ($script:newsJob) { Remove-Job $script:newsJob -Force }
    if ($phraseWindow) { $phraseWindow.Dispose() }
    $form.Dispose()
    $wake.Dispose()
    $single.ReleaseMutex()
    $single.Dispose()
}
if ($script:restartRequested) {
    Start-Process (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -ArgumentList ('-NoProfile -STA -ExecutionPolicy Bypass -File "'+$appPath+'"')
}
