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
        $arguments = (@('--incognito', '--new-window') + $urls) -join ' '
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
$private = New-Control Button '새 시크릿 창' 560 19 136 35 $header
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
    $bitmap = New-Object Drawing.Bitmap(54,54)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $brush = New-Object Drawing.SolidBrush([Drawing.ColorTranslator]::FromHtml($color))
    $font = New-Object Drawing.Font('Malgun Gothic',19,[Drawing.FontStyle]::Bold)
    $fmt = New-Object Drawing.StringFormat
    try {
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.TextRenderingHint = 'AntiAliasGridFit'
        $graphics.FillEllipse($brush,1,1,52,52)
        $fmt.Alignment = 'Center'
        $fmt.LineAlignment = 'Center'
        $bounds = New-Object Drawing.RectangleF(0,0,54,54)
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
        $button = New-Control Button $macros[$i].Name 0 0 150 116 $panel
        Style-Button $button 'White' '#203932'
        $button.Margin = New-Object Windows.Forms.Padding(4,4,6,6)
        $button.FlatAppearance.MouseOverBackColor = '#DEEEE6'
        $button.TextImageRelation = 'ImageAboveText'
        $button.Image = New-MacroImage $macros[$i].Name ([int]$macros[$i].Icon)
        $tip.SetToolTip($button, ($macros[$i].Urls -join [Environment]::NewLine))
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

$add.Add_Click({ Edit-Macro -1 })
$private.Add_Click({ Open-Private @() })
$open.Add_Click({ if ($addressBox.Text.Trim()) { Open-Private @($addressBox.Text) } })
$form.AcceptButton = $open
Render-Macros
$installedVersion = [version]'1.2.0'
$appPath = $PSCommandPath
$baseUrl = 'https://raw.githubusercontent.com/jsanghwan-rgb/personal-macro-browser/main'
$updateButton = New-Control Button '업데이트 확인' 552 522 144 35 $form
$status = New-Control Label '버전 1.2.0' 24 526 518 48 $form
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
$form.Add_Shown({ Check-Update })

[void]$form.ShowDialog()
$form.Dispose()
