$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Join-Path $env:LOCALAPPDATA 'PersonalMacroBrowser'
trap {
 $detail=$_.Exception.ToString()
 try{[IO.Directory]::CreateDirectory($root)|Out-Null;[IO.File]::WriteAllText((Join-Path $root 'startup-error.log'),$detail,(New-Object Text.UTF8Encoding($false)))}catch{}
 try{[void][Windows.Forms.MessageBox]::Show($detail,'개인 매크로 브라우저 오류')}catch{}
 break
}
$folder=Join-Path $root 'App'
$macroFile=Join-Path $root 'macros.vault'
$phraseFile=Join-Path $root 'phrases.vault'
$permitHistoryFile=Join-Path $root 'permit-field-history.vault'
$zoomFile=Join-Path $root 'site-zoom.vault'
$profileFile=Join-Path $root 'profile.vault'
$settingsFile=Join-Path $root 'settings.json'
$backupBase=[Environment]::GetFolderPath('MyDocuments')
if (!$backupBase) { $backupBase = $root }
$backupFolder=Join-Path $backupBase 'PersonalMacroBrowserBackups'
if([IO.File]::Exists($settingsFile)){try{$savedSettings=Get-Content $settingsFile -Raw|ConvertFrom-Json;if($savedSettings.BackupFolder){$backupFolder=[string]$savedSettings.BackupFolder}}catch{}}
$deps=Join-Path $folder 'WebView2'
Add-Type -AssemblyName System.Security
Add-Type -Path (Join-Path $deps 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $deps 'Microsoft.Web.WebView2.WinForms.dll')
$lockFile=Join-Path $root 'account.lock'
function New-Button($text,$parent,$x,$y,$w,$h,$bg='#EAF0F5',$fg='#29465C') {
 $b=New-Object Windows.Forms.Button;$b.Text=$text;$b.SetBounds($x,$y,$w,$h);$b.FlatStyle='Flat';$b.FlatAppearance.BorderSize=0;$b.BackColor=$bg;$b.ForeColor=$fg;$b.Cursor='Hand';$parent.Controls.Add($b);return $b
}
function Get-Verifier([string]$password,[byte[]]$salt) {
 $derive=New-Object Security.Cryptography.Rfc2898DeriveBytes($password,$salt,310000)
 try {return $derive.GetBytes(32)} finally {$derive.Dispose()}
}
function Read-LocalLock {
 if ([IO.File]::Exists($lockFile)) { ConvertFrom-Json ([IO.File]::ReadAllText($lockFile)) }
}
function Test-LocalPassword($record,[string]$password) {
 if (!$record) { return $false }
 $salt = [Convert]::FromBase64String($record.salt)
 $expected = [Convert]::FromBase64String($record.verifier)
 if ($salt.Length -ne 32 -or $expected.Length -ne 32) { throw '잠금 설정 파일의 형식이 올바르지 않습니다.' }
 [byte[]]$actual = Get-Verifier $password $salt
 try {
  $difference = 0
  for ($i=0; $i -lt $actual.Length; $i++) { $difference = $difference -bor ($actual[$i] -bxor $expected[$i]) }
  return $difference -eq 0
 } finally { [Array]::Clear($actual,0,$actual.Length) }
}
function Save-LocalLock([string]$username,[string]$password,[switch]$Replace) {
 $salt = New-Object byte[] 32
 $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
 try { $rng.GetBytes($salt) } finally { $rng.Dispose() }
 [byte[]]$verifier = Get-Verifier $password $salt
 $tempLock = $lockFile+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
 try {
  $record = @{
   username=$username; salt=[Convert]::ToBase64String($salt)
   verifier=[Convert]::ToBase64String($verifier); iterations=310000
  } | ConvertTo-Json -Compress
  [IO.Directory]::CreateDirectory($root) | Out-Null
  [IO.File]::WriteAllText($tempLock,$record,[Text.UTF8Encoding]::new($false))
  if ($Replace) { [IO.File]::Replace($tempLock,$lockFile,[NullString]::Value) }
  else { [IO.File]::Move($tempLock,$lockFile) }
 } finally {
  [Array]::Clear($verifier,0,$verifier.Length)
  if ([IO.File]::Exists($tempLock)) { Remove-Item -LiteralPath $tempLock -Force -ErrorAction SilentlyContinue }
 }
}
function Set-LocalPassword([string]$current,[string]$newPassword,[string]$confirmation) {
 if ($newPassword.Length -lt 8) { throw '새 비밀번호를 8자 이상 입력하세요.' }
 if ($newPassword -cne $confirmation) { throw '새 비밀번호와 확인이 일치하지 않습니다.' }
 $mutex = [Threading.Mutex]::new($false,'Local\PersonalMacroBrowser.AccountLock')
 $ownsMutex = $false
 try {
  try { $ownsMutex = $mutex.WaitOne(2000) }
  catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
  if (!$ownsMutex) { throw '다른 창에서 비밀번호를 변경 중입니다. 잠시 후 다시 시도하세요.' }
  $record = Read-LocalLock
  if (!(Test-LocalPassword $record $current)) { throw '현재 비밀번호를 확인하세요.' }
  if ($newPassword -ceq $current) { throw '현재 비밀번호와 다른 새 비밀번호를 입력하세요.' }
  Save-LocalLock $record.username $newPassword -Replace
 } finally {
  if ($ownsMutex) { $mutex.ReleaseMutex() }
  $mutex.Dispose()
 }
}
function New-PasswordField($owner,[string]$caption,[int]$y,[int]$width) {
 $label = New-Object Windows.Forms.Label
 $label.Text = $caption
 $label.SetBounds(20,$y,$width,22)
 $owner.Controls.Add($label)
 $box = New-Object Windows.Forms.TextBox
 $box.SetBounds(20,($y+24),$width,28)
 $box.UseSystemPasswordChar = $true
 $box.AccessibleName = $caption
 $owner.Controls.Add($box)
 return $box
}
function Show-ChangeLocalPassword($owner,[switch]$UpdateSession) {
 $dialog = New-Object Windows.Forms.Form
 $dialog.Text = '비밀번호 변경'
 $dialog.ClientSize = New-Object Drawing.Size(400,286)
 $dialog.StartPosition = 'CenterParent'
 $dialog.FormBorderStyle = 'FixedDialog'
 $dialog.MaximizeBox = $false
 $dialog.MinimizeBox = $false
 $dialog.ShowInTaskbar = $false
 $dialog.Font = $owner.Font
 $dialog.BackColor = '#F0F5F1'
 $current = New-PasswordField $dialog '현재 비밀번호' 16 360
 $newPassword = New-PasswordField $dialog '새 비밀번호' 80 360
 $confirmation = New-PasswordField $dialog '새 비밀번호 확인' 144 360
 $status = New-Object Windows.Forms.Label
 $status.SetBounds(20,202,360,37)
 $status.ForeColor = '#536C61'
 $status.Text = '새 비밀번호는 8자 이상 입력하세요.'
 $dialog.Controls.Add($status)
 $save = New-Button '변경' $dialog 270 240 110 32 '#186751' 'White'
 $cancel = New-Button '취소' $dialog 150 240 110 32
 $cancel.DialogResult = 'Cancel'
 $dialog.CancelButton = $cancel
 $dialog.AcceptButton = $save
 $dialog.ActiveControl = $current
 $save.Add_Click({
  try {
   Set-LocalPassword $current.Text $newPassword.Text $confirmation.Text
   if ($UpdateSession) { $script:sessionPassword = $newPassword.Text }
   $dialog.DialogResult = 'OK'
  } catch {
   $status.ForeColor = '#A52828'
   $status.Text = $_.Exception.GetBaseException().Message
  }
 })
 try { return $dialog.ShowDialog($owner) -eq 'OK' }
 finally {
  $current.Clear()
  $newPassword.Clear()
  $confirmation.Clear()
  $dialog.Dispose()
 }
}
function Unlock-LocalApp {
 $saved = Read-LocalLock
 $dialog=New-Object Windows.Forms.Form
 if($saved){$dialog.Text='로그인'}else{$dialog.Text='처음 설정'}
 $dialog.ClientSize=New-Object Drawing.Size(390,250)
 $dialog.StartPosition='CenterScreen'
 $dialog.FormBorderStyle='FixedDialog'
 $dialog.MaximizeBox=$false
 $dialog.MinimizeBox=$false
 $dialog.Font=New-Object Drawing.Font('Malgun Gothic',10)
 $dialog.BackColor='#F0F5F1'
 $title=New-Object Windows.Forms.Label
 if($saved){$title.Text='브라우저 잠금 해제'}else{$title.Text='이 PC에서 사용할 잠금 설정'}
 $title.Font=New-Object Drawing.Font('Malgun Gothic',14,[Drawing.FontStyle]::Bold)
 $title.SetBounds(20,18,350,30);$dialog.Controls.Add($title)
 $id=New-Object Windows.Forms.TextBox;$id.SetBounds(20,66,350,30);if($saved){$id.Text=[string]$saved.username}else{$id.Text='jsanghwan'};$dialog.Controls.Add($id)
 $pw=New-Object Windows.Forms.TextBox;$pw.SetBounds(20,108,350,30);$pw.PasswordChar='●';$dialog.Controls.Add($pw)
 if(-not $saved){$pw2=New-Object Windows.Forms.TextBox;$pw2.SetBounds(20,150,350,30);$pw2.PasswordChar='●';$dialog.Controls.Add($pw2)}
 $status=New-Object Windows.Forms.Label;if($saved){$status.Text='아이디와 잠금 비밀번호를 입력하세요.'}else{$status.Text='잠금 비밀번호를 한 번 더 입력하세요.'};$status.ForeColor='#536C61';$status.SetBounds(20,185,350,24);$dialog.Controls.Add($status)
 $submit=New-Button $(if($saved){'로그인'}else{'설정 저장'}) $dialog 260 211 110 32 '#186751' 'White'
 if ($saved) {
  $change = New-Button '비밀번호 변경' $dialog 123 211 127 32
  $change.Add_Click({
   if (Show-ChangeLocalPassword $dialog) {
    $pw.Clear()
    [void]$pw.Focus()
    $status.Text = '변경했습니다. 새 비밀번호로 로그인하세요.'
   }
  })
 }
 $submit.Add_Click({
  try {
   if($saved){
    $record = Read-LocalLock
    if ($id.Text -cne $record.username -or !(Test-LocalPassword $record $pw.Text)) {
     $pw.Clear();$status.Text='아이디 또는 비밀번호를 확인하세요.';return
    }
   } else {
    if($id.Text.Trim() -ne 'jsanghwan'){$status.Text='아이디는 jsanghwan으로 설정됩니다.';return}
    if($pw.Text.Length -lt 8){$status.Text='비밀번호를 8자 이상 입력하세요.';return}
    if($pw.Text -cne $pw2.Text){$status.Text='두 비밀번호가 일치하지 않습니다.';return}
    Save-LocalLock 'jsanghwan' $pw.Text
   }
   $script:sessionPassword=$pw.Text
   $pw.Clear()
   if($pw2){$pw2.Clear()}
   $dialog.DialogResult='OK'
   $dialog.Close()
  } catch { $status.Text = $_.Exception.GetBaseException().Message }
 })
 $dialog.AcceptButton=$submit
 $dialog.Add_FormClosed({if($dialog.DialogResult -ne 'OK'){$script:loginCancelled=$true}})
 $result=$dialog.ShowDialog()
 $dialog.Dispose()
 if($result -ne 'OK'){exit}
}
function Save-Json($path,$value) {
 [IO.Directory]::CreateDirectory($root)|Out-Null
 $plain=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @($value) -Depth 5))
 $entropy=[Text.Encoding]::UTF8.GetBytes('PersonalMacroBrowser-v2')
 $protected=[Security.Cryptography.ProtectedData]::Protect($plain,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
 $tmp=$path+'.'+[Guid]::NewGuid().ToString()+'.tmp'
 try {
  [IO.File]::WriteAllBytes($tmp,$protected)
  if([IO.File]::Exists($path)){[IO.File]::Replace($tmp,$path,$path+'.bak')}else{[IO.File]::Move($tmp,$path)}
 } finally {
  [Array]::Clear($plain,0,$plain.Length)
  [Array]::Clear($protected,0,$protected.Length)
  if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}
 }
}
function Expand-Records($records) {
 foreach($record in $records){
  if($record -is [Array]){Expand-Records $record}
  elseif($null -ne $record){$record}
 }
}
function Read-FavoriteRows($rows) {
 foreach($row in $rows) {
  if($null -eq $row){continue}
  if($row -is [array]){Read-FavoriteRows $row;continue}
  if($row.PSObject.Properties['value'] -and !$row.Urls){Read-FavoriteRows $row.value;continue}
  $urls=@(foreach($entry in $row.Urls){
    $uri=$null
    if([uri]::TryCreate([string]$entry,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('https','http')){$uri.AbsoluteUri}
  })
  if(!$urls.Count){continue}
  $label=([string]$row.Name).Trim()
  if(!$label){$label=([uri]$urls[0]).Host}
  [pscustomobject]@{Name=$label;Urls=$urls;Icon=$row.Icon}
 }
}
function Load-Json($path,$legacyPath) {
 $fallback = $path+'.bak'
 if([IO.File]::Exists($path) -or [IO.File]::Exists($fallback)){
  $entropy=[Text.Encoding]::UTF8.GetBytes('PersonalMacroBrowser-v2')
  foreach ($candidate in @($path,$fallback)) {
   if (![IO.File]::Exists($candidate)) { continue }
   $plain = $null
   try {
    $protected=[IO.File]::ReadAllBytes($candidate)
    $plain=[Security.Cryptography.ProtectedData]::Unprotect($protected,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    $decoded=ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($plain))
    return ,@(Expand-Records $decoded)
   } catch { $readError = $_ }
   finally { if ($null -ne $plain) { [Array]::Clear($plain,0,$plain.Length) } }
  }
  throw $readError
 }
 if([IO.File]::Exists($legacyPath)){
  $decoded=ConvertFrom-Json ([IO.File]::ReadAllText($legacyPath));$old=@(Expand-Records $decoded)
  Save-Json $path $old
  Remove-Item -LiteralPath $legacyPath -Force
  return ,$old
 }
 return ,@()
}

Unlock-LocalApp
$storedRows=Load-Json $macroFile (Join-Path $root 'macros.json')
$macros=@(Read-FavoriteRows $storedRows)
if($storedRows.Count -gt 0 -and $macros.Count -eq 0){
 foreach($candidate in @('macros.json','macros.json.bak')){
  $candidatePath=Join-Path $root $candidate
  if(![IO.File]::Exists($candidatePath)){continue}
  try{$raw=ConvertFrom-Json ([IO.File]::ReadAllText($candidatePath));$found=@(Read-FavoriteRows $raw)}catch{continue}
  if($found.Count){
   [IO.File]::Copy($macroFile,($macroFile+'.before-repair-'+[guid]::NewGuid()))
   Save-Json $macroFile $found
   $macros=$found
   break
  }
 }
}
$phrases=Load-Json $phraseFile (Join-Path $root 'phrases.json')
$script:siteZoom = @{}
try {
 foreach ($entry in (Load-Json $zoomFile $null)) {
  if ($entry.Host -and $entry.Factor -ge 0.5 -and $entry.Factor -le 2) { $script:siteZoom[[string]$entry.Host] = [double]$entry.Factor }
 }
} catch {}
$personalInfo=@(Load-Json $profileFile (Join-Path $root 'profile.json'))|Select-Object -First 1
if(-not $personalInfo){$personalInfo=[pscustomobject]@{Name='';Phone='';Email='';Address=''}}
[Windows.Forms.Application]::EnableVisualStyles()
$form=New-Object Windows.Forms.Form
$form.Text='개인 매크로 브라우저'
$form.ClientSize=New-Object Drawing.Size(1440,900)
$form.MinimumSize=New-Object Drawing.Size(780,460)
$form.StartPosition='CenterScreen'
$form.Font=New-Object Drawing.Font('Malgun Gothic',9)
$form.BackColor='#F3F6FA'
$top=New-Object Windows.Forms.Panel;$top.Dock='Top';$top.Height=39;$top.BackColor='#F3F6FA';$form.Controls.Add($top)
$back=New-Button ([string][char]0xE72B) $top 8 6 25 27
$forward=New-Button ([string][char]0xE72A) $top 35 6 25 27
$refresh=New-Button ([string][char]0xE72C) $top 62 6 25 27
$homeButton=New-Button ([string][char]0xE80F) $top 89 6 25 27
$iconFont=New-Object Drawing.Font('Segoe MDL2 Assets',10)
foreach($button in @($back,$forward,$refresh,$homeButton)){$button.Font=$iconFont;$button.TextAlign='MiddleCenter'}
$tooltips=New-Object Windows.Forms.ToolTip
$tooltips.AutoPopDelay=5000;$tooltips.InitialDelay=500;$tooltips.ReshowDelay=100
$back.AccessibleName='뒤로';$forward.AccessibleName='앞으로';$refresh.AccessibleName='새로고침';$homeButton.AccessibleName='홈'
$tooltips.SetToolTip($back,'뒤로');$tooltips.SetToolTip($forward,'앞으로');$tooltips.SetToolTip($refresh,'새로고침');$tooltips.SetToolTip($homeButton,'홈')
$address=New-Object Windows.Forms.TextBox;$address.Font=New-Object Drawing.Font('Malgun Gothic',10);$address.AccessibleName='웹 주소';$top.Controls.Add($address)
$go=New-Button ([string][char]0xE8FB) $top 0 6 26 27 '#D9E7FA' '#234C77';$go.Font=$iconFont;$go.AccessibleName='주소 이동';$tooltips.SetToolTip($go,'주소로 이동')
$lockButton=New-Button ([string][char]0xE72E) $top 0 6 26 27;$lockButton.Font=$iconFont;$lockButton.AccessibleName='잠금';$tooltips.SetToolTip($lockButton,'잠금 화면')
$update=New-Button ([string][char]0xE777) $top 0 6 26 27;$update.Font=$iconFont;$update.AccessibleName='최신 버전 확인';$tooltips.SetToolTip($update,'최신 버전 확인')
$compactFont = $form.Font
$compactIconFont = New-Object Drawing.Font('Segoe MDL2 Assets', 10)
$ribbonTextFlags = [Windows.Forms.TextFormatFlags]'NoPrefix,SingleLine,VerticalCenter,PreserveGraphicsClipping,NoPadding'

function New-RibbonIcon($label, [int]$glyph, $parent, [int]$x, [int]$y, $bg='#EAF0F5', $fg='#29465C') {
 $button = New-Button ([string][char]$glyph) $parent $x $y 28 24 $bg $fg
 $button.Font = $compactIconFont
 $button.AccessibleName = $label
 $tooltips.SetToolTip($button, $label)
 return $button
}

function Update-RibbonScroll($state, [int]$step = 0) {
 $overflow = $state.Items.Width -gt $state.Row.ClientSize.Width
 $arrowWidth = if ($overflow) { 44 } else { 0 }
 $state.View.Width = [Math]::Max(0,$state.Row.ClientSize.Width-$arrowWidth)
 $limit = [Math]::Max(0, $state.Items.Width - $state.View.ClientSize.Width)
 $offset = [Math]::Max(0, [Math]::Min($limit, -$state.Items.Left + $step))
 $state.Items.Left = -$offset
 $state.Previous.Visible = $overflow
 $state.Next.Visible = $overflow
 $state.Previous.Enabled = $offset -gt 0
 $state.Next.Enabled = $offset -lt $limit
}

function New-RibbonList($parent, [int]$x, [int]$y, $label) {
 $row = New-Object Windows.Forms.Panel
 $row.SetBounds($x, $y, ($parent.ClientSize.Width - $x - 4), 29)
 $parent.Controls.Add($row)
 $row.Anchor = 'Top,Left,Right'

 $view = New-Object Windows.Forms.Panel
 $view.SetBounds(0, 0, $row.Width, 28)
 $row.Controls.Add($view)

 $items = New-Object Windows.Forms.FlowLayoutPanel
 $items.SetBounds(0, 0, 1, 28)
 $items.WrapContents = $false
 $items.FlowDirection = 'LeftToRight'
 $view.Controls.Add($items)

 $previous = New-RibbonIcon "$label 왼쪽으로" 0xE76B $row ($row.Width - 43) 1
 $next = New-RibbonIcon "$label 오른쪽으로" 0xE76C $row ($row.Width - 21) 1
 $previous.Width = 20
 $next.Width = 20
 $previous.Anchor = 'Top,Right'
 $next.Anchor = 'Top,Right'
 $state = [pscustomobject]@{ Row=$row; Items=$items; View=$view; Previous=$previous; Next=$next }
 $previous.Tag = $state
 $next.Tag = $state
 $row.Tag = $state
 $items.Tag = $state
 $previous.Add_Click({ param($sender,$eventArgs) Update-RibbonScroll $sender.Tag (-180) })
 $next.Add_Click({ param($sender,$eventArgs) Update-RibbonScroll $sender.Tag 180 })
 $row.Add_SizeChanged({ param($sender,$eventArgs) Update-RibbonScroll $sender.Tag })
 Update-RibbonScroll $state
 return $items
}

function New-RibbonItem([string]$name, [int]$glyph, $parent) {
 $measureBounds = [Drawing.Size]::new(32767, 32767)
 $nameWidth = [Windows.Forms.TextRenderer]::MeasureText($name, $compactFont, $measureBounds, $ribbonTextFlags).Width
 $width = [Math]::Max(48, [Math]::Min(156, $nameWidth + 29))
 $button = New-Button '' $parent 0 0 $width 26 'White' '#29465C'
 $button.Margin = New-Object Windows.Forms.Padding(0,1,4,1)
 $button.Font = $compactFont
 $button.FlatAppearance.BorderSize = 1
 $button.FlatAppearance.BorderColor = '#DCE5EC'
 $button.AccessibleName = $name
 $button.Name = [string][char]$glyph
 $tooltips.SetToolTip($button, $name)
 # Draw the icon and the name separately so the Windows button renderer
 # cannot hide a Korean caption when the fallback font needs more space.
 $button.Add_Paint({
  param($sender, $eventArgs)
  $iconBounds = [Drawing.Rectangle]::new(5, 1, 16, ($sender.Height - 2))
  $nameBounds = [Drawing.Rectangle]::new(23, 1, ($sender.Width - 29), ($sender.Height - 2))
  [Windows.Forms.TextRenderer]::DrawText($eventArgs.Graphics, $sender.Name,
   $compactIconFont, $iconBounds, $sender.ForeColor, ($ribbonTextFlags -bor [Windows.Forms.TextFormatFlags]::HorizontalCenter))
  [Windows.Forms.TextRenderer]::DrawText($eventArgs.Graphics, $sender.AccessibleName,
   $sender.Font, $nameBounds, $sender.ForeColor, ($ribbonTextFlags -bor [Windows.Forms.TextFormatFlags]::EndEllipsis))
 })
 return $button
}

function Finish-RibbonList($items, [switch]$KeepPosition) {
 $width = 0
 foreach ($button in $items.Controls) { $width += $button.Width + $button.Margin.Horizontal }
 if (!$KeepPosition) { $items.Left = 0 }
 $items.Width = [Math]::Max(1, $width)
 Update-RibbonScroll $items.Tag
}

function New-ReportRibbonGroup([string]$name,[int]$x,[int]$width,[bool]$fixedRight,[int]$captionWidth = 98) {
 $group = New-Object Windows.Forms.Panel
 $group.SetBounds($x,0,$width,$ribbon.ClientSize.Height)
 $group.AccessibleName = $name
 $ribbon.Controls.Add($group)
 $group.Anchor = if ($fixedRight) { 'Top,Right' } else { 'Top,Left,Right' }
 if ($fixedRight) {
  $divider = New-Object Windows.Forms.Panel
  $divider.SetBounds(0,8,1,42)
  $divider.BackColor = '#D3DFEE'
  $group.Controls.Add($divider)
 }
 if ($captionWidth -gt 0) {
  $caption = New-Object Windows.Forms.Label
  $caption.Text = $name
  $caption.ForeColor = '#375778'
  $caption.SetBounds(8,4,$captionWidth,19)
  $group.Controls.Add($caption)
 }
 return $group
}

function Register-RibbonTool([string]$id,[string]$section,[string]$label,$button,[scriptblock]$action) {
 $script:ribbonTools.Add([pscustomobject]@{ Id=$id; Section=$section; Label=$label; Button=$button; Action=$action })
}

function Get-WorkFormDirectory($workForm) {
 $documents = [Environment]::GetFolderPath('MyDocuments')
 if (!$documents) { $documents = $root }
 $workRoot = Join-Path $documents '개인 매크로 브라우저 업무 양식'
 return Join-Path $workRoot $workForm.Label
}

function Get-PersonalDownloadDirectories {
 $directories = @(
  try {
   $downloads = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
   if ($downloads) { [Environment]::ExpandEnvironmentVariables($downloads) }
  } catch {}
  Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
  [Environment]::GetFolderPath('DesktopDirectory')
 )
 $directories | Select-Object -Unique | Where-Object { [IO.Directory]::Exists($_) }
}

function Get-EquipmentPlanTemplate([switch]$Choose) {
 $templateFolder = Join-Path $root 'CustomWorkTemplates'
 $path = Join-Path $templateFolder 'equipment-plan.xlsx'
 if (!$Choose -and [IO.File]::Exists($path)) { return $path }
 $directories = @(Get-PersonalDownloadDirectories)
 $source = ''
 if (!$Choose) {
  $downloaded = @(foreach ($directory in $directories) {
   Get-ChildItem -LiteralPath $directory -Filter '장비사용계획서*.xlsx' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^장비사용계획서(?: ?\(\d+\))?\.xlsx$' }
  })
  $source = ($downloaded | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName
 }
 if (!$source) {
  $picker = New-Object Windows.Forms.OpenFileDialog
  try {
   $picker.Title = '장비사용계획서로 사용할 원본 Excel 선택'
   $picker.Filter = 'Excel 통합문서 (*.xlsx)|*.xlsx'
   if ($directories.Count) { $picker.InitialDirectory = $directories[0] }
   if ($picker.ShowDialog($form) -ne 'OK') { return }
   $source = $picker.FileName
  } finally { $picker.Dispose() }
 }
 if ([IO.Path]::GetExtension($source) -ine '.xlsx') { throw '장비사용계획서에 사용할 .xlsx 파일을 선택하세요.' }
 if ($source -ieq $path) { return $path }
 [void][IO.Directory]::CreateDirectory($templateFolder)
 $stage = Join-Path $templateFolder ([guid]::NewGuid().ToString('N')+'.tmp')
 try {
  [IO.File]::Copy($source,$stage,$false)
  [IO.File]::SetAttributes($stage,[IO.FileAttributes]::Normal)
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive = [IO.Compression.ZipFile]::OpenRead($stage)
  try {
   if (!$archive.GetEntry('xl/workbook.xml')) { throw '선택한 파일에서 Excel 통합문서를 찾을 수 없습니다.' }
  } finally { $archive.Dispose() }
  if ([IO.File]::Exists($path)) { [IO.File]::Replace($stage,$path,[NullString]::Value) }
  else { [IO.File]::Move($stage,$path) }
 } finally { if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) } }
 return $path
}

function Get-LunarHolidayDate($calendar, [int]$year, [int]$month, [int]$day) {
 $leapMonth = $calendar.GetLeapMonth($year)
 if ($leapMonth -gt 0 -and $leapMonth -le $month) { $month++ }
 return $calendar.ToDateTime($year, $month, $day, 0, 0, 0, 0).Date
}

function Get-KoreanWorkHolidays([int]$year) {
 $dates = [Collections.Generic.HashSet[datetime]]::new()
 $culture = [Globalization.CultureInfo]::InvariantCulture
 # Published dates take priority over calculated holidays, including the 2026 election.
 $published = @{
  2026 = '01-01 02-16 02-17 02-18 03-01 03-02 05-01 05-05 05-24 05-25 06-03 06-06 07-17 08-15 08-17 09-24 09-25 09-26 10-03 10-05 10-09 12-25'
  2027 = '01-01 02-06 02-07 02-08 02-09 03-01 05-01 05-03 05-05 05-13 06-06 07-17 07-19 08-15 08-16 09-14 09-15 09-16 10-03 10-04 10-09 10-11 12-25 12-27'
 }
 if ($published.ContainsKey($year)) {
  foreach ($day in ($published[$year] -split ' ')) {
   [void]$dates.Add([datetime]::ParseExact("$year-$day", 'yyyy-MM-dd', $culture))
  }
  return ,$dates
 }

 $calendar = [Globalization.KoreanLunisolarCalendar]::new()
 $seollal = Get-LunarHolidayDate $calendar $year 1 1
 $buddha = Get-LunarHolidayDate $calendar $year 4 8
 $chuseok = Get-LunarHolidayDate $calendar $year 8 15
 $weekendSubstitutes = @(foreach ($day in @('03-01','05-01','05-05','07-17','08-15','10-03','10-09','12-25')) {
  [datetime]::ParseExact("$year-$day", 'yyyy-MM-dd', $culture)
 })
 $weekendSubstitutes += $buddha
 $lunarBreaks = @($seollal.AddDays(-1), $seollal, $seollal.AddDays(1),
                  $chuseok.AddDays(-1), $chuseok, $chuseok.AddDays(1))
 $fixed = @([datetime]::new($year, 1, 1), [datetime]::new($year, 6, 6))
 $counts = @{}
 foreach ($day in ($weekendSubstitutes + $lunarBreaks + $fixed)) {
  [void]$dates.Add($day)
  $counts[$day] = 1 + [int]$counts[$day]
 }
 if ($year -eq 2028) { [void]$dates.Add([datetime]::new(2028, 4, 12)) }
 $triggerDates = @(foreach ($day in $weekendSubstitutes) {
  if ($day.DayOfWeek -in @('Saturday','Sunday') -or $counts[$day] -gt 1) { $day }
 })
 $triggerDates += @(foreach ($day in $lunarBreaks) {
  if ($day.DayOfWeek -eq 'Sunday' -or ($day.DayOfWeek -ne 'Saturday' -and $counts[$day] -gt 1)) { $day }
 })
 foreach ($trigger in ($triggerDates | Sort-Object)) {
  $candidate = $trigger.AddDays(1)
  while ($candidate.DayOfWeek -in @('Saturday','Sunday') -or $dates.Contains($candidate)) {
   $candidate = $candidate.AddDays(1)
  }
  [void]$dates.Add($candidate)
 }
 return ,$dates
}

function Get-NextKoreanWorkday([datetime]$date, [hashtable]$holidayYears) {
 $candidate = $date.Date
 do {
  $candidate = $candidate.AddDays(1)
  if (!$holidayYears.ContainsKey($candidate.Year)) {
   $holidayYears[$candidate.Year] = Get-KoreanWorkHolidays $candidate.Year
  }
 } while ($candidate.DayOfWeek -in @('Saturday','Sunday') -or $holidayYears[$candidate.Year].Contains($candidate))
 return $candidate
}

function Open-DatedWorkForms($jobs,[datetime]$reportDate,[datetime]$planDate,[bool]$openAfter=$true) {
 $jobJson = ConvertTo-Json -InputObject @($jobs) -Depth 3 -Compress
 $jobToken = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($jobJson))
 $dateToken = $reportDate.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
 $planToken = $planDate.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
 $worker = @'
$ErrorActionPreference = 'Stop'
$inputJobs = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('WORKFORM_JOBS_TOKEN')))
$jobs = @($inputJobs)
$openAfter = 'WORKFORM_OPEN_TOKEN' -eq '1'
$date = [datetime]::ParseExact('WORKFORM_DATE_TOKEN', 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
$planDate = [datetime]::ParseExact('WORKFORM_PLAN_TOKEN', 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
$locale = [Globalization.CultureInfo]::GetCultureInfo('ko-KR')
$changes = New-Object 'System.Collections.Generic.List[object]'
$linkedDates = New-Object 'System.Collections.Generic.List[object]'

function Add-DateChange($cell, [string]$text, [switch]$ForceText, [switch]$FitText) {
 if ($cell.HasFormula) { throw '날짜 칸에 기존 수식이 있어 값을 덮어쓸 수 없습니다.' }
 if ([string]$cell.Value2 -cne $text -or ($FitText -and !$cell.ShrinkToFit)) {
  $changes.Add([pscustomobject]@{ Cell=$cell; Text=$text; ForceText=$ForceText.IsPresent; FitText=$FitText.IsPresent })
 }
}

function Get-HalfDayWeather([hashtable]$weatherByHour, [int]$firstHour) {
 $conditions = @(foreach ($hour in $firstHour..($firstHour + 11)) { $weatherByHour[$hour] })
 if ($conditions.Count -ne 12 -or $conditions -contains $null) { return '' }
 $rainHours = 0
 $snowHours = 0
 foreach ($condition in $conditions) {
  if ($condition -eq '뇌우') { return '뇌우' }
  if ($condition -eq '비') { $rainHours++ }
  if ($condition -eq '눈') { $snowHours++ }
 }
 $wetHours = $rainHours + $snowHours
 if ($wetHours) {
  $wet = if ($rainHours -and $snowHours) { '비·눈' } elseif ($rainHours) { '비' } else { '눈' }
  if ($wetHours -le 3) { return '한때 '+$wet }
  return $wet
 }
 return ($conditions | Group-Object | Sort-Object @{Expression='Count';Descending=$true},Name | Select-Object -First 1).Name
}

function Format-ReportWeather($forecast, [datetime]$reportDay) {
 $times = @($forecast.hourly.time)
 $codes = @($forecast.hourly.weather_code)
 if ($forecast.utc_offset_seconds -ne 32400 -or $times.Count -ne $codes.Count) { return $null }
 $day = $reportDay.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
 $hours = @{}
 for ($i = 0; $i -lt $times.Count; $i++) {
  if ([string]$times[$i] -notmatch "^$($day)T([01][0-9]|2[0-3]):00$") { continue }
  $hour = [int]$Matches[1]
  $hours[$hour] = switch -Regex ([string]$codes[$i]) {
   '^[01]$' { '맑음' }
   '^2$' { '구름 많음' }
   '^3$' { '흐림' }
   '^(45|48)$' { '안개' }
   '^(51|53|55|56|57|61|63|65|66|67|80|81|82)$' { '비' }
   '^(71|73|75|77|85|86)$' { '눈' }
   '^(95|96|97|99)$' { '뇌우' }
  }
 }
 $morning = Get-HalfDayWeather $hours 0
 $afternoon = Get-HalfDayWeather $hours 12
 if (!$morning -and !$afternoon) { return $null }
 if ($morning -eq $afternoon -and $morning -notlike '한때 *') { return $morning }
 return ('오전 {0}·오후 {1}' -f $(if($morning){$morning}else{'확인 필요'}), $(if($afternoon){$afternoon}else{'확인 필요'}))
}

function Get-ReportWeather([datetime]$reportDay) {
 # Use hourly forecasts for Onsan-eup at Korea local time, including dates after long weekends.
 $url = 'https://api.open-meteo.com/v1/forecast?latitude=35.431&longitude=129.360&hourly=weather_code&forecast_days=8&timezone=Asia%2FSeoul'
 try {
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $forecast = Invoke-RestMethod -Uri $url -TimeoutSec 5 -ErrorAction Stop
  return (Format-ReportWeather $forecast $reportDay)
 } catch { return $null }
}

function Update-ReportDates($sheet) {
 $header = $sheet.Range('A4')
 $headerText = [string]$header.Value2
 $datePrefix = [regex]'^\s*\d{4}\s*년\s*\d{1,2}\s*월\s*\d{1,2}\s*일(?:\s*[월화수목금토일]요일)?'
 $shortDate = [regex]'\d{1,2}\s*월\s*\d{1,2}\s*일'
 $todaySection = $sheet.Range('B6')
 $nextSection = $sheet.Range('H6')
 if (!$datePrefix.IsMatch($headerText) -or !$shortDate.IsMatch([string]$todaySection.Value2) -or
     !$shortDate.IsMatch([string]$nextSection.Value2)) { throw '일보 양식의 날짜 칸을 찾을 수 없습니다.' }
 $updatedHeader = $datePrefix.Replace($headerText, $date.ToString('yyyy년 MM월 dd일 dddd', $locale), 1)
 $weatherField = [regex]'(날씨\s*:[ \t]*)[^\r\n]*'
 $weather = $forecastWeather
 if (!$weather -and ($updatedHeader -cne $headerText -or !$weatherField.IsMatch($updatedHeader) -or
                    $weatherField.Match($updatedHeader).Value -match '\(예보\)\s*$')) { $weather = '확인 필요' }
 if ($weather) {
  if ($weatherField.IsMatch($updatedHeader)) {
   $updatedHeader = $weatherField.Replace($updatedHeader, '${1}'+$weather, 1)
  } else {
   $updatedHeader += '  날씨: '+$weather
  }
 }
 Add-DateChange $header $updatedHeader -FitText:([bool]$header.MergeCells -and $weather -like '오전 *')
 Add-DateChange $todaySection ($shortDate.Replace([string]$todaySection.Value2, $date.ToString('MM월 dd일', $locale), 1))
 Add-DateChange $nextSection ($shortDate.Replace([string]$nextSection.Value2, $planDate.ToString('MM월 dd일', $locale), 1))
}

function Update-JsaDates($book) {
 $dotDate = $date.ToString('yyyy.MM.dd', $locale)
 $listDate = $date.ToString('yyyy년     MM월     dd일', $locale)
 $master = $book.Worksheets.Item('일반JSA')
 if (([string]$master.Range('T4').Value2 -replace '\s+', '') -ne 'D-JSA일자') {
  throw '일반JSA 양식의 D-JSA 일자 칸을 찾을 수 없습니다.'
 }
 Add-DateChange ($master.Range('Z4')) $dotDate -ForceText
 foreach ($sheet in $book.Worksheets) {
  if ($sheet.Name -ne $master.Name -and ([string]$sheet.Range('T4').Value2 -replace '\s+', '') -eq 'D-JSA일자') {
   $dateCell = $sheet.Range('Z4')
   if ($dateCell.HasFormula) {
    if ([string]$dateCell.Value2 -cne $dotDate) { $linkedDates.Add($dateCell) }
   } else {
    Add-DateChange $dateCell $dotDate -ForceText
   }
  }
  foreach ($row in @(63, 85)) {
   if (([string]$sheet.Range("T$row").Value2 -replace '\s+', '') -eq '작업일자') {
    Add-DateChange ($sheet.Range("AA$row")) $listDate
   }
  }
 }
}

function Update-EquipmentPlanDate($book) {
 $cover = $book.Worksheets.Item('표지')
 if (([string]$cover.Range('B18').Value2 -replace '\s+', '') -ne '작업일자') {
  throw '장비사용계획서 표지에서 작업일자 칸을 찾을 수 없습니다.'
 }
 $dateText = $date.ToString('yyyy.MM.dd', $locale)
 Add-DateChange ($cover.Range('D18')) $dateText -ForceText
 $linkedAddresses = @{
  '1.작업개요' = 'B5'
  '8.작업지휘자 지정 및 특별안전보건교육' = 'C12'
 }
 foreach ($sheet in $book.Worksheets) {
  $address = $linkedAddresses[$sheet.Name]
  if (!$address) { continue }
  $linked = $sheet.Range($address)
  $formula = ([string]$linked.Formula).Replace("'",'').Replace('$','')
  if ($linked.HasFormula -and $formula -eq '=표지!D18' -and [string]$linked.Value2 -cne $dateText) {
   $linkedDates.Add($linked)
  }
 }
}

$excel = $null
$created = $false
$failures = [Collections.Generic.List[string]]::new()
try {
 $forecastWeather = if ($jobs | Where-Object { $_.Key -in @('unit-price','construction') }) { Get-ReportWeather $date }
 try { $excel = [Runtime.InteropServices.Marshal]::GetActiveObject('Excel.Application') } catch {}
 if ($excel -and !$excel.Visible) {
  [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel)
  $excel = $null
 }
 if (!$excel) { $excel = New-Object -ComObject Excel.Application; $created = $true }
 if ($openAfter) { $excel.Visible = $true }
 foreach ($job in $jobs) {
  $opened = $null
  $openedHere = $false
  $stage = ''
  $changes.Clear()
  $linkedDates.Clear()
  try {
   $path = [string]$job.Path
   if ($job.Source) {
    $stage = Join-Path ([IO.Path]::GetDirectoryName($path)) ('.pmb-'+[guid]::NewGuid().ToString('N')+'.xlsx')
    [IO.File]::Copy([string]$job.Source,$stage,$false)
    [IO.File]::SetAttributes($stage,[IO.FileAttributes]::Normal)
   } else {
    foreach ($book in $excel.Workbooks) { if ($book.FullName -ieq $path) { $opened = $book; break } }
   }
   if (!$opened) {
    $opened = $excel.Workbooks.Open($(if($stage){$stage}else{$path}),0,$false)
    $openedHere = $true
   }
   if ($opened.ReadOnly) { throw '읽기 전용으로 열렸습니다. 다른 창에서 같은 파일을 닫은 후 다시 눌러 주세요.' }
   if (!$opened.Saved -and !$openAfter) { throw 'Excel에 저장하지 않은 변경이 있습니다. 저장 후 다시 준비해 주세요.' }
   $canSave = $openedHere -or $opened.Saved
   switch ($job.Key) {
    'unit-price'   { Update-ReportDates ($opened.Worksheets.Item('단가')) }
    'construction' { Update-ReportDates ($opened.Worksheets.Item('공사')) }
    'jsa'          { Update-JsaDates $opened }
    'equipment-plan' { Update-EquipmentPlanDate $opened }
    default        { throw '지원하지 않는 업무 양식입니다.' }
   }
   foreach ($change in $changes) {
    if ($change.ForceText) { $change.Cell.Value2 = "'"+$change.Text }
    else { $change.Cell.Value2 = $change.Text }
    if ($change.FitText) { $change.Cell.MergeArea.ShrinkToFit = $true }
   }
   foreach ($cell in $linkedDates) { [void]$cell.Calculate() }
   if ($canSave -and ($changes.Count -or $linkedDates.Count)) { $opened.Save() }
   if ($stage) {
    $opened.Close($false)
    $opened = $null
    [IO.File]::Move($stage,$path)
    $stage = ''
    if ($openAfter) { $opened = $excel.Workbooks.Open($path,0,$false) }
   } elseif (!$openAfter -and $openedHere) {
    $opened.Close($false)
    $opened = $null
   }
   if ($openAfter -and $opened) { $opened.Activate() }
  } catch {
   $failures.Add([IO.Path]::GetFileName([string]$job.Path)+' · '+$_.Exception.Message)
   if ($openedHere -and $opened) { try { $opened.Close($false) } catch {} }
  } finally {
   if ($stage -and [IO.File]::Exists($stage)) { try { [IO.File]::Delete($stage) } catch {} }
  }
 }
} catch { $failures.Add($_.Exception.Message) }
finally {
 if ($created -and $excel) {
  try { if (!$openAfter -or !$excel.Workbooks.Count) { $excel.Quit() } } catch {}
 }
}
if ($failures.Count -or !$openAfter) {
 Add-Type -AssemblyName System.Windows.Forms
 $message = if ($failures.Count) { '준비하지 못했거나 열지 못한 파일:'+[Environment]::NewLine+($failures -join [Environment]::NewLine) }
            else { $jobs.Count.ToString()+'개 업무 양식을 준비했습니다.' }
 [void][Windows.Forms.MessageBox]::Show($message,'업무 양식 준비')
}
'@
 $worker = $worker.Replace('WORKFORM_JOBS_TOKEN',$jobToken).Replace('WORKFORM_DATE_TOKEN',$dateToken)
 $worker = $worker.Replace('WORKFORM_PLAN_TOKEN',$planToken).Replace('WORKFORM_OPEN_TOKEN',$(if($openAfter){'1'}else{'0'}))
 $jobFolder = Join-Path $root 'Jobs'
 [void][IO.Directory]::CreateDirectory($jobFolder)
 $workerPath = Join-Path $jobFolder ([guid]::NewGuid().ToString('N')+'.txt')
 try {
  [IO.File]::WriteAllText($workerPath,$worker,[Text.UTF8Encoding]::new($false))
  $workerHash = (Get-FileHash -LiteralPath $workerPath).Hash
  $fileToken = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($workerPath))
  $launcher = @'
$ErrorActionPreference='Stop'
$p=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('WORKER_FILE_TOKEN'))
try {
 $bytes=[IO.File]::ReadAllBytes($p)
 $sha=[Security.Cryptography.SHA256]::Create()
 try { $hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') } finally { $sha.Dispose() }
 if ($hash -ne 'WORKER_HASH_TOKEN') { throw '업무 양식 작업 파일이 손상되었습니다.' }
 $work=[Text.Encoding]::UTF8.GetString($bytes)
} finally { [IO.File]::Delete($p) }
& ([scriptblock]::Create($work))
'@
  $launcher = $launcher.Replace('WORKER_FILE_TOKEN',$fileToken).Replace('WORKER_HASH_TOKEN',$workerHash)
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launcher))
  Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -ErrorAction Stop -ArgumentList @('-NoProfile','-STA','-EncodedCommand',$encoded)
 } catch {
  if ([IO.File]::Exists($workerPath)) { [IO.File]::Delete($workerPath) }
  throw
 }
}

function Get-WorkFormDates {
  $korea = [TimeZoneInfo]::FindSystemTimeZoneById('Korea Standard Time')
  $today = [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::UtcNow, $korea).Date
  $holidayYears = @{}
  $reportDate = Get-NextKoreanWorkday $today $holidayYears
  $planDate = Get-NextKoreanWorkday $reportDate $holidayYears
  return [pscustomobject]@{ Work=$reportDate; Plan=$planDate }
}

function Get-WorkFormJob($workForm,[datetime]$reportDate,[switch]$NewCopy,[string]$CustomTemplate) {
  $directory = Get-WorkFormDirectory $workForm
  [void][IO.Directory]::CreateDirectory($directory)
  $dayKey = $reportDate.ToString('yyyy-MM-dd')
  $prefix = $workForm.Title+'-'+$dayKey+'-'
  $template = $CustomTemplate
  $fileSuffix = '.xlsx'
  if (!$template -and $workForm.Key -eq 'jsa') {
   $defaultJsa = Join-Path (Join-Path $root 'CustomWorkTemplates') 'jsa.xlsx'
   if ([IO.File]::Exists($defaultJsa)) {
    $template = $defaultJsa
    # Resume only work created from this revision of the default JSA form.
    $templateId = (Get-FileHash -LiteralPath $defaultJsa).Hash.Substring(0,12).ToLowerInvariant()
    $fileSuffix = '-'+$templateId+'.xlsx'
   }
  }
  $document = $null
  if (!$NewCopy -and !$CustomTemplate) {
   $document = Get-ChildItem -LiteralPath $directory -File -Filter ($prefix+'*'+$fileSuffix) |
    Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
  }
  if ($document) {
   return [pscustomobject]@{ Path=$document.FullName; Key=$workForm.Key; Source='' }
  }
 if (!$template -and $workForm.Key -eq 'equipment-plan') {
  $template = Get-EquipmentPlanTemplate
  if (!$template) { return }
 }
  if (!$template) {
   $template = Join-Path (Join-Path $folder 'Templates') ($workForm.Key+'.xlsx')
   if (!$NewCopy) {
    $previous = Get-ChildItem -LiteralPath $directory -File -Filter ($workForm.Title+'-*.xlsx') |
     Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
    if ($previous) { $template = $previous.FullName }
   }
  }
  if (![IO.File]::Exists($template)) { throw '선택한 업무 양식 파일을 찾을 수 없습니다.' }
  $stamp = Get-Date -Format 'HHmmss-fff'
  $serial = [Guid]::NewGuid().ToString('N').Substring(0,6)
  $path = Join-Path $directory ($prefix+$stamp+'-'+$serial+$fileSuffix)
  return [pscustomobject]@{ Path=$path; Key=$workForm.Key; Source=$template }
}

function Open-WorkForm($workForm, [switch]$NewCopy, [switch]$OpenFolder, [switch]$RegisterTemplate) {
 try {
  if ($OpenFolder) {
   $directory = Get-WorkFormDirectory $workForm
   [void][IO.Directory]::CreateDirectory($directory)
   Start-Process -FilePath $directory -ErrorAction Stop
   return
  }
  $template = ''
  if ($RegisterTemplate) {
   $template = Get-EquipmentPlanTemplate -Choose
   if (!$template) { return }
   $NewCopy = $true
  }
  $dates = Get-WorkFormDates
  $job = Get-WorkFormJob $workForm $dates.Work -NewCopy:$NewCopy -CustomTemplate $template
  if ($job) { Open-DatedWorkForms @($job) $dates.Work $dates.Plan }
 } catch {
  [void][Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, $workForm.Title)
 }
}

$ribbon = New-Object Windows.Forms.Panel
$ribbon.Width = $form.ClientSize.Width
$ribbon.Dock = 'Top'
$ribbon.Height = 54
$ribbon.BackColor = '#E9F0FA'
$form.Controls.Add($ribbon)

$ribbonWidth = $ribbon.ClientSize.Width
$favoritesGroup = New-ReportRibbonGroup '즐겨찾기' 4 ($ribbonWidth-617) $false
$reportGroup = New-ReportRibbonGroup '일보' ($ribbonWidth-613) 123 $true
$safetyGroup = New-ReportRibbonGroup '안전 문서' ($ribbonWidth-490) 184 $true
$inputGroup = New-ReportRibbonGroup '자동 입력' ($ribbonWidth-306) 162 $true
$settingsGroup = New-ReportRibbonGroup '관리' ($ribbonWidth-144) 140 $true -captionWidth 0
foreach ($panel in @($favoritesGroup,$reportGroup,$safetyGroup,$inputGroup,$settingsGroup)) {
 $panel.Anchor = 'Top,Left'
}
$inventoryCatalogs = @{
 belt = @{ Title='벨트 조회'; File='Belt-Catalog.json'; Search='조업부서 · 규격 · 품번 검색'; Hint='수량은 원본의 조업부서별 수량입니다.' }
 bearing = @{ Title='베어링 조회'; File='Bearing-Catalog.json'; Search='설치 위치 · 베어링 품번 검색'; Hint='베어링 품번은 원본 엑셀 기준입니다.' }
 filter = @{ Title='필터 수량'; File='Filter-Catalog.json' }
}
$script:ribbonTools = [Collections.Generic.List[object]]::new()
$ribbonSections = @(
 [pscustomobject]@{Id='reports'; Label='일보'; Panel=$reportGroup},
 [pscustomobject]@{Id='safety'; Label='안전 문서'; Panel=$safetyGroup},
 [pscustomobject]@{Id='input'; Label='자동 입력'; Panel=$inputGroup}
)

$addMacro = New-RibbonIcon '즐겨찾기 추가' 0xE710 $favoritesGroup 4 25 '#D9E7FA' '#234C77'
$favPanel = New-RibbonList $favoritesGroup 36 23 '즐겨찾기'
$paletteButton = New-RibbonItem '팔레트' 0xE70F $inputGroup
$paletteButton.SetBounds(7,24,70,26)
$paletteButton.BackColor = '#D9E7FA'
$fillButton = New-RibbonItem '자동완성' 0xE8D1 $inputGroup
$fillButton.SetBounds(81,24,78,26)
$paletteButton.Add_Click({Toggle-PhrasePalette})
$fillButton.Add_Click({Fill-Profile})
Register-RibbonTool 'palette' 'input' '팔레트' $paletteButton { Toggle-PhrasePalette }
Register-RibbonTool 'fill' 'input' '자동완성' $fillButton { Fill-Profile }

$settingsButton = New-Button '설정' $settingsGroup 7 24 34 26 'White' '#29465C'
$settingsMenu = New-Object Windows.Forms.ContextMenuStrip
$settingsMenu.Items.Add('로그인 기억 탭 열기').Add_Click({
 $currentUrl = [string]$script:activeWeb.Source
 if (!(Test-LoginTabAddress $currentUrl)) { $currentUrl = '' }
 Open-BrowserTab $currentUrl -RememberLogin
})
$settingsMenu.Items.Add('내 정보 설정').Add_Click({Edit-Profile})
$settingsMenu.Items.Add('잠금 비밀번호 변경').Add_Click({
 if (Show-ChangeLocalPassword $form -UpdateSession) {
  [void][Windows.Forms.MessageBox]::Show($form,'잠금 비밀번호를 변경했습니다.','변경 완료')
 }
})
$settingsMenu.Items.Add('암호화 백업 내보내기').Add_Click({Export-Backup})
$settingsMenu.Items.Add('암호화 백업 가져오기').Add_Click({Import-Backup})
$settingsMenu.Items.Add('저장 경로 확인 또는 변경').Add_Click({Show-StorageSettings})
$settingsMenu.Items.Add('리본 버튼 편집').Add_Click({Show-RibbonEditor})
$settingsButton.Add_Click({$settingsMenu.Show($settingsButton,0,$settingsButton.Height)})
$beltListButton = New-Button '벨트 목록' $settingsGroup 7 1 59 22 'White' '#29465C'
$beltListButton.AccessibleDescription = '조업부서, 규격 또는 품번으로 벨트 검색'
$beltListButton.Add_Click({ Show-InventoryLookup belt })
$bearingListButton = New-Button '베어링 목록' $settingsGroup 69 1 66 22 'White' '#29465C'
$bearingListButton.AccessibleDescription = '모터와 FAN의 설치 위치 및 베어링 품번 검색'
$bearingListButton.Add_Click({ Show-InventoryLookup bearing })
$filterListButton = New-Button '필터 수량' $settingsGroup 138 1 80 22 'White' '#29465C'
$filterListButton.AccessibleDescription = '부서별 큰필터 및 작은필터 수량 조회'
$filterListButton.Add_Click({ Show-FilterCatalog })
$lookupButton = New-Button '조회' $settingsGroup 44 24 34 26 '#D9E7FA' '#29465C'
$tooltips.SetToolTip($lookupButton,'JSA 빈칸 검사, 문서 검색, 부서 담당자')
$lookupMenu = New-Object Windows.Forms.ContextMenuStrip
$lookupMenu.Items.Add('JSA 빈칸 검사').Add_Click({Show-JsaBlankCheck})
$lookupMenu.Items.Add('날짜별 문서 검색').Add_Click({Show-WorkDocumentSearch})
$lookupMenu.Items.Add('부서 담당자 조회').Add_Click({Show-DepartmentLookup})
$lookupMenu.Items.Add('담당자 연락처').Add_Click({Show-DepartmentLookup -PhoneBook})
$lookupMenu.Items.Add('벨트 조회').Add_Click({Show-InventoryLookup belt})
$lookupMenu.Items.Add('벨트 목록 가져오기').Add_Click({Import-InventoryCatalog belt})
$lookupMenu.Items.Add('베어링 조회').Add_Click({Show-InventoryLookup bearing})
$lookupMenu.Items.Add('베어링 목록 가져오기').Add_Click({Import-InventoryCatalog bearing})
$lookupMenu.Items.Add('필터 수량 조회').Add_Click({Show-FilterCatalog})
[void]$lookupMenu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
$lookupMenu.Items.Add('다음 근무일 양식 준비').Add_Click({Show-WorkBundle})
$lookupMenu.Items.Add('허가서 · JSA 나란히 보기 및 대조').Add_Click({Show-PermitJsaPanel})
$lookupMenu.Items.Add('JSA 참여자 조 관리').Add_Click({Show-JsaCrew})
$lookupMenu.Items.Add('작업별 양식 관리').Add_Click({Show-NamedWorkTemplates})
$lookupMenu.Items.Add('사진 이름 지정').Add_Click({Show-WorkPhotoCopy})
$hiddenRibbonMenu = $lookupMenu.Items.Add('숨긴 리본 버튼')
$hiddenRibbonMenu.Visible = $false
$lookupButton.Add_Click({$lookupMenu.Show($lookupButton,0,$lookupButton.Height)})
$materialsButton = New-Button '사급자재' $settingsGroup 81 24 54 26 '#D9E7FA' '#234C77'
$materialsButton.AccessibleDescription = '월별 사급자재 관리대장 편집 및 인쇄'
$tooltips.SetToolTip($materialsButton,'사급자재 관리대장')
$materialsButton.Add_Click({ Show-MaterialsLedger })

$workForms = @(
 [pscustomobject]@{ Label='단가'; Title='단가작업일보'; Key='unit-price'; Glyph=0xE9F9 },
 [pscustomobject]@{ Label='공사'; Title='공사일보'; Key='construction'; Glyph=0xE8A5 },
 [pscustomobject]@{ Label='JSA'; Title='JSA'; Key='jsa'; Glyph=0xE9D9 },
 [pscustomobject]@{ Label='장비사용계획서'; Title='장비사용계획서'; Key='equipment-plan'; Glyph=0xE8B7 }
)
$workButtonX = 7
$gptHelper = Join-Path $folder 'JsaPhoto.ps1'
if ([IO.File]::Exists($gptHelper)) { . $gptHelper }
foreach ($workForm in $workForms) {
 $isJsa = $workForm.Key -eq 'jsa'
 $isEquipmentPlan = $workForm.Key -eq 'equipment-plan'
 $isSafetyDocument = $isJsa -or $isEquipmentPlan
 $group = if ($isSafetyDocument) { $safetyGroup } else { $reportGroup }
 $button = New-RibbonItem $workForm.Label $workForm.Glyph $group
 if ($isEquipmentPlan) { $button.SetBounds(181,24,$button.Width,26) }
 else { $button.SetBounds($(if($isJsa){7}else{$workButtonX}),24,54,26) }
 if ($isJsa) { $button.BackColor = '#D9E7FA' }
 $button.Tag = $workForm
 $button.AccessibleDescription = $workForm.Title+' 열기'
 $workTip = $workForm.Title+' 열기 · 우클릭으로 새 사본 만들기'
 if (!$isSafetyDocument) { $workTip += [Environment]::NewLine+'날씨: 온산읍 오전·오후 예보 (Open-Meteo)' }
 $tooltips.SetToolTip($button, $workTip)
 $button.Add_Click({ param($sender,$eventArgs) Open-WorkForm $sender.Tag })
 $section = if ($isSafetyDocument) { 'safety' } else { 'reports' }
 Register-RibbonTool $workForm.Key $section $workForm.Title $button { param($tool) Open-WorkForm $tool.Button.Tag }

 $menu = New-Object Windows.Forms.ContextMenuStrip
 $copyItem = $menu.Items.Add('새 작업용 사본 열기')
 $copyItem.Tag = $workForm
 $copyItem.Add_Click({ param($sender,$eventArgs) Open-WorkForm $sender.Tag -NewCopy })
 $templateItem = $menu.Items.Add('등록한 양식으로 새 사본 열기')
 $templateItem.Tag = $workForm
 $templateItem.Add_Click({ param($sender,$eventArgs) Show-WorkBundle $sender.Tag.Key })
 $folderItem = $menu.Items.Add('저장 폴더 열기')
 $folderItem.Tag = $workForm
 $folderItem.Add_Click({ param($sender,$eventArgs) Open-WorkForm $sender.Tag -OpenFolder })
 $button.ContextMenuStrip = $menu
 if ($isEquipmentPlan) {
  $registerItem = $menu.Items.Add('기본 장비사용계획서 바꾸기')
  $registerItem.Tag = $workForm
  $registerItem.Add_Click({ param($sender,$eventArgs) Open-WorkForm $sender.Tag -RegisterTemplate })
 }
 if ($isJsa) {
  $menu.Items.Add('허가서 · JSA 나란히 보기 및 대조').Add_Click({ Show-PermitJsaPanel })
  $menu.Items.Add('참여자 명단 불러오기').Add_Click({ Show-JsaCrew })
  $checkItem = $menu.Items.Add('JSA 빈칸 검사')
  $checkItem.Add_Click({ Show-JsaBlankCheck })
  $compareItem = $menu.Items.Add('JSA 수정 전후 비교')
  $compareItem.Add_Click({ Show-JsaComparison })
  $compareButton = New-RibbonItem '비교' 0xE8AB $safetyGroup
  $compareButton.SetBounds(65,24,54,26)
  $compareButton.AccessibleDescription = 'JSA 수정 전후 비교'
  $tooltips.SetToolTip($compareButton, 'JSA 수정 전후 비교')
  $compareButton.Add_Click({ Show-JsaComparison })
  Register-RibbonTool 'jsa-compare' 'safety' 'JSA 수정 전후 비교' $compareButton { Show-JsaComparison }
 }
 if ($isJsa -and (Get-Command Open-JsaChat -ErrorAction SilentlyContinue)) {
  $gptButton = New-RibbonItem 'GPT' 0xE8BD $safetyGroup
  $gptButton.SetBounds(123,24,54,26)
  $gptButton.AccessibleDescription = '연결한 ChatGPT 대화 열기'
  $gptButton.Add_Click({ Open-JsaChat })
  Register-RibbonTool 'gpt' 'safety' 'GPT' $gptButton { Open-JsaChat }
  $tooltips.SetToolTip($gptButton, 'JSA를 작성하는 ChatGPT 대화 열기')
  $gptItem = $menu.Items.Add('JSA ChatGPT 대화 열기')
  $gptItem.Add_Click({ Open-JsaChat })
  $gptMenu = New-Object Windows.Forms.ContextMenuStrip
  $linkItem = $gptMenu.Items.Add('연결할 대화 변경')
  $linkItem.Add_Click({ Open-JsaChat -ChooseConversation })
  $gptButton.ContextMenuStrip = $gptMenu
 }
 $workButtonX += 58
}

$palette = New-Object Windows.Forms.Form
$palette.Text = '자동 입력 팔레트'
$palette.FormBorderStyle = 'SizableToolWindow'
$palette.ShowInTaskbar = $false
$palette.StartPosition = 'Manual'
$palette.ClientSize = [Drawing.Size]::new(348, 306)
$palette.MinimumSize = [Drawing.Size]::new(290, 210)
$palette.Font = $form.Font
$palette.BackColor = '#F7F9FC'
$palette.KeyPreview = $true
$script:phraseTarget = $null
$script:paletteHotkey = $null
$palette.Add_KeyDown({
 param($sender, $eventArgs)
 if ($eventArgs.KeyCode -eq 'Escape') {
  $sender.Hide()
  $eventArgs.SuppressKeyPress = $true
 }
})
$palette.Add_FormClosing({
 param($sender, $eventArgs)
 if ($eventArgs.CloseReason -eq 'UserClosing') {
  $eventArgs.Cancel = $true
  $sender.Hide()
 }
})

$searchLabel = New-Object Windows.Forms.Label
$searchLabel.Text = '검색'
$searchLabel.SetBounds(12, 16, 35, 20)
$palette.Controls.Add($searchLabel)
$search = New-Object Windows.Forms.TextBox
$search.SetBounds(48, 12, 208, 25)
$search.Anchor = 'Top,Left,Right'
$search.AccessibleName = '자동 입력 문구 찾기'
$palette.Controls.Add($search)
$addPhrase = New-Button '+ 추가' $palette 266 10 70 28 '#DCEFE7' '#17634F'
$addPhrase.Anchor = 'Top,Right'

$phraseList = New-Object Windows.Forms.DataGridView
$phraseList.SetBounds(12, 48, 324, 224)
$phraseList.Anchor = 'Top,Bottom,Left,Right'
$phraseList.ReadOnly = $true
$phraseList.AllowUserToAddRows = $false
$phraseList.AllowUserToDeleteRows = $false
$phraseList.AllowUserToResizeRows = $false
$phraseList.AllowUserToResizeColumns = $false
$phraseList.RowHeadersVisible = $false
$phraseList.MultiSelect = $false
$phraseList.StandardTab = $true
$phraseList.ScrollBars = 'Vertical'
$phraseList.BackgroundColor = 'White'
$phraseList.RowTemplate.Height = 28
$phraseList.AccessibleName = '저장한 자동 입력 문구'
$phraseNameColumn = New-Object Windows.Forms.DataGridViewTextBoxColumn
$phraseNameColumn.HeaderText = '문구'
$phraseNameColumn.AutoSizeMode = 'Fill'
$phraseNameColumn.SortMode = 'NotSortable'
[void]$phraseList.Columns.Add($phraseNameColumn)
$phrasePinColumn = New-Object Windows.Forms.DataGridViewButtonColumn
$phrasePinColumn.HeaderText = '고정'
$phrasePinColumn.Width = 58
$phrasePinColumn.SortMode = 'NotSortable'
[void]$phraseList.Columns.Add($phrasePinColumn)
$palette.Controls.Add($phraseList)
$phraseHint = New-Object Windows.Forms.Label
$phraseHint.Text = '문구 클릭: 입력   ☆ 클릭: 고정 또는 해제'
$phraseHint.SetBounds(12, 281, 324, 20)
$phraseHint.Anchor = 'Bottom,Left,Right'
$palette.Controls.Add($phraseHint)

$foldButton = New-Button '⌃' $top 0 6 26 27
$foldButton.AccessibleName = '리본 숨기기'
$tooltips.SetToolTip($foldButton,'리본 숨기기')
$foldButton.Add_Click({
 $ribbon.Visible = -not $ribbon.Visible
 if ($ribbon.Visible) {
  $foldButton.Text = '⌃'
  $foldButton.AccessibleName = '리본 숨기기'
 } else {
  $palette.Hide()
  $foldButton.Text = '⌄'
  $foldButton.AccessibleName = '리본 펼치기'
 }
 $tooltips.SetToolTip($foldButton,$foldButton.AccessibleName)
})

$newTabButton = New-Button '+' $top 117 6 26 27 '#E3EBF6' '#234C77'
$newTabButton.AccessibleName = '새 탭'
$tooltips.SetToolTip($newTabButton,'새 탭 열기')
$tabCloseFont = [Drawing.Font]::new('Segoe UI',12,[Drawing.FontStyle]::Bold)
$tabListHost = New-Object Windows.Forms.Panel
$tabListHost.SetBounds(148,5,370,29)
$top.Controls.Add($tabListHost)
$tabListHost.AccessibleName = '업무 탭'
$tabs = New-RibbonList $tabListHost 0 0 '업무 탭'
$captureButton = New-Button '영역 캡처' $top 0 6 76 27
$zoomDownButton = New-Button '−' $top 0 6 26 27
$zoomResetButton = New-Button '100%' $top 0 6 46 27
$zoomUpButton = New-Button '+' $top 0 6 26 27
$displayButton = New-Button '…' $top 0 6 29 27
$inventoryImportButton = New-Button '목록 가져오기' $top 0 6 112 27 '#D9E7FA' '#234C77'
$inventoryImportButton.Add_Click({
 if ($script:activeWeb.Tag.LookupCatalog) { Import-InventoryCatalog $script:activeWeb.Tag.LookupCatalog }
})
$displayButton.AccessibleName = '화면 도구'
$tooltips.SetToolTip($displayButton,'화면 도구 · 확대, 축소, 영역 캡처')
$tooltips.SetToolTip($zoomResetButton,'현재 사이트 배율 초기화')
$tooltips.SetToolTip($zoomDownButton,'현재 사이트 축소')
$tooltips.SetToolTip($zoomUpButton,'현재 사이트 확대')

$displayMenu = New-Object Windows.Forms.ContextMenuStrip
$displayMenu.Items.Add('확대').Add_Click({ Set-CurrentBrowserZoom 1 })
$displayMenu.Items.Add('축소').Add_Click({ Set-CurrentBrowserZoom -1 })
$resetDisplayItem = $displayMenu.Items.Add('배율 초기화')
$resetDisplayItem.Add_Click({ Set-CurrentBrowserZoom 0 })
[void]$displayMenu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
$displayMenu.Items.Add('영역 캡처').Add_Click({ Show-BrowserCapture })
$displayButton.Add_Click({
 $resetDisplayItem.Text = '배율 초기화 · 현재 ' + $zoomResetButton.Text
 $displayMenu.Show($displayButton,0,$displayButton.Height)
})

function Resize-NavigationRow {
 $wide = $top.ClientSize.Width -ge 1050
 $showInventoryImport = $script:activeWeb -and $script:activeWeb.Tag.LookupCatalog
 $inventoryImportButton.Visible = $showInventoryImport
 $inlineTools = @($zoomUpButton,$zoomResetButton,$zoomDownButton,$captureButton)
 foreach ($button in $inlineTools) { $button.Visible = $wide }
 $displayButton.Visible = !$wide
 $right = $top.ClientSize.Width - 8
 $actions = @($foldButton,$update,$lockButton)
 if ($wide) { $actions += $inlineTools } else { $actions += $displayButton }
 $actions += $go
 if ($showInventoryImport) { $actions += $inventoryImportButton }
 foreach ($button in $actions) {
  $right -= $button.Width
  $button.Left = $right
  $right -= 3
 }
 $usable = $right - $tabListHost.Left - 6
 $tabLimit = [Math]::Min(520,[Math]::Max(8,[Math]::Min($usable-156,[int]($usable*0.58))))
 $tabListHost.Width = [Math]::Min($tabLimit,[Math]::Max(8,$tabs.Width+4))
 $addressLeft = $tabListHost.Right + 6
 $address.SetBounds($addressLeft,([int](($top.Height-$address.PreferredHeight)/2)),[Math]::Max(1,$right-$addressLeft),$address.PreferredHeight)
}
$top.Add_SizeChanged({ Resize-NavigationRow })
Resize-NavigationRow

$browserViewport = New-Object Windows.Forms.Panel
$browserViewport.Dock = 'Fill'
$browserViewport.AutoScroll = $true
$browserViewport.AccessibleName = '웹페이지 가로 및 세로 스크롤'
$form.Controls.Add($browserViewport)
$browserCanvas = New-Object Windows.Forms.Panel
$browserCanvas.Anchor = 'Top,Left'
$browserCanvas.Margin = [Windows.Forms.Padding]::Empty
$browserViewport.Controls.Add($browserCanvas)
$web = New-Object Microsoft.Web.WebView2.WinForms.WebView2
$web.Dock = 'Fill'
$browserCanvas.Controls.Add($web)
# Docking is applied from the back to the front of the control collection.
$form.Controls.SetChildIndex($browserViewport, 0)
$form.Controls.SetChildIndex($top, 1)
$form.Controls.SetChildIndex($ribbon, 2)
$webProfilePath=Join-Path $env:TEMP ('MacroBrowser-'+[Guid]::NewGuid().ToString('N'))
$loginProfilePath=Join-Path $root 'LoginWebView'
$script:activeWeb = $web
$script:lastPrivateWeb = $web
$script:gptWeb = $null
$script:gptInitializing = $false
$script:gptPendingUrl = ''
$script:homeHtml=''
$script:desktopPageViewport = $false
$script:permitHistory = $null
function Convert-Url([string]$s){$s=$s.Trim();if($s -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://'){$s='https://'+$s};$u=$null;if(-not[Uri]::TryCreate($s,[UriKind]::Absolute,[ref]$u)-or$u.Scheme -notin @('https','http')){throw '웹 주소를 확인하세요.'};return $u.AbsoluteUri}

function Resize-BrowserCanvas {
 # Desktop pages can size fixed-height content using the WebView viewport.
 $minimum = [Drawing.Size]::Empty
 if ($script:desktopPageViewport) { $minimum = [Drawing.Size]::new(1440,800) }
 $width = $browserViewport.Width
 $height = $browserViewport.Height
 $verticalBarWidth = [Windows.Forms.SystemInformation]::VerticalScrollBarWidth
 $horizontalBarHeight = [Windows.Forms.SystemInformation]::HorizontalScrollBarHeight
 $vertical = $minimum.Height -gt $height
 $horizontal = $minimum.Width -gt ($width - [int]$vertical * $verticalBarWidth)
 $vertical = $minimum.Height -gt ($height - [int]$horizontal * $horizontalBarHeight)
 $canvasWidth = [Math]::Max($minimum.Width, $width - [int]$vertical * $verticalBarWidth)
 $canvasHeight = [Math]::Max($minimum.Height, $height - [int]$horizontal * $horizontalBarHeight)
 $browserViewport.SuspendLayout()
 try {
  $browserViewport.AutoScrollMinSize = $minimum
  $browserCanvas.Size = [Drawing.Size]::new($canvasWidth,$canvasHeight)
 } finally { $browserViewport.ResumeLayout($true) }
}

function Set-BrowserPageViewport([string]$url) {
 $uri = $null
 $desktopPage = ($script:activeWeb -ne $script:gptWeb -and
  [Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('http','https'))
 if ($desktopPage -eq $script:desktopPageViewport) { return }
 $script:desktopPageViewport = $desktopPage
 Resize-BrowserCanvas
 $browserViewport.AutoScrollPosition = [Drawing.Point]::Empty
}

function Move-BrowserViewport([string]$axis,[int]$amount) {
 if (!$script:desktopPageViewport -or !$amount) { return }
 $position = $browserViewport.AutoScrollPosition
 $x = -$position.X
 $y = -$position.Y
 if ($axis -eq 'x' -and $browserViewport.HorizontalScroll.Visible) {
  $max = [Math]::Max(0,$browserCanvas.Width - $browserViewport.ClientSize.Width)
  $x = [Math]::Max(0,[Math]::Min($max,$x + $amount))
 } elseif ($axis -eq 'y' -and $browserViewport.VerticalScroll.Visible) {
  $max = [Math]::Max(0,$browserCanvas.Height - $browserViewport.ClientSize.Height)
  $y = [Math]::Max(0,[Math]::Min($max,$y + $amount))
 }
 if ($x -ne -$position.X -or $y -ne -$position.Y) {
  $browserViewport.AutoScrollPosition = [Drawing.Point]::new($x,$y)
 }
}

$browserWheelScript = @'
(() => {
  if (!/^https?:$/.test(location.protocol)) return;
  const mainDocument = window === window.top;
  const pattern = /^pmb-wheel:([xy]):-?[0-9]{1,4}$/;
  const send = message => window.chrome.webview.postMessage(message);

  if (mainDocument) {
    window.addEventListener('message', event => {
      if (event.source && event.source !== window &&
          typeof event.data === 'string' && pattern.test(event.data)) send(event.data);
    });
  }

  function hasScrollRoom(node, axis, amount, root) {
    if (!(node instanceof Element)) return false;
    const style = getComputedStyle(node);
    let overflow = axis === 'x' ? style.overflowX : style.overflowY;
    if (node === root && node === document.documentElement && overflow === 'visible' && document.body) {
      const bodyStyle = getComputedStyle(document.body);
      overflow = axis === 'x' ? bodyStyle.overflowX : bodyStyle.overflowY;
    }
    if (node === root ? /^(hidden|clip)$/.test(overflow) : !/^(auto|scroll|overlay)$/.test(overflow)) {
      return false;
    }
    const maximum = axis === 'x' ? node.scrollWidth - node.clientWidth : node.scrollHeight - node.clientHeight;
    if (maximum <= 1) return false;
    let position = axis === 'x' ? node.scrollLeft : node.scrollTop;
    if (axis === 'x' && style.direction === 'rtl') position += maximum;
    return amount > 0 ? position < maximum - 1 : position > 1;
  }

  window.addEventListener('wheel', event => {
    if (!event.isTrusted || event.defaultPrevented || event.ctrlKey || event.metaKey) return;
    const horizontal = event.shiftKey || Math.abs(event.deltaX) > Math.abs(event.deltaY);
    const axis = horizontal ? 'x' : 'y';
    const amount = horizontal ? event.deltaX || event.deltaY : event.deltaY;
    if (!Number.isFinite(amount) || amount === 0) return;
    const root = document.scrollingElement;
    if (event.composedPath().some(node => hasScrollRoom(node, axis, amount, root)) ||
        hasScrollRoom(root, axis, amount, root)) return;
    // Scrolling within the page takes priority. Forward only the remaining wheel direction.
    const scale = event.deltaMode === 1 ? 18 : event.deltaMode === 2 ? 600 : 1;
    const pixels = Math.sign(amount) * Math.min(1000, Math.max(1, Math.round(Math.abs(amount) * scale)));
    const message = 'pmb-wheel:' + axis + ':' + pixels;
    if (mainDocument) send(message);
    else window.top.postMessage(message, '*');
  }, { passive: true });
})();
'@

$permitHistoryScript = @'
(() => {
  'use strict';
  const channel = 'pmb-permit-history';
  const origin = 'https://she-p.koreazinc.co.kr';
  if (location.origin !== origin || !window.chrome?.webview) return;
  try { if (window.top.location.origin !== origin) return; } catch { return; }

  const webview = window.chrome.webview;
  const inputTypes = /^(text|search|email|tel|url|number|date|time|datetime-local|month|week)$/;
  const privateField = /비밀번호|비번|패스워드|주민등록|외국인등록|생년월일|인증번호|계좌번호|카드번호|password|passwd|passcode|otp|token|secret|creditcard|birthdate|dateofbirth|socialsecurity/i;
  const normalize = value => String(value ?? '').normalize('NFKC').toLowerCase().replace(/[^a-z0-9가-힣]/g, '').replace(/필수(?:입력)?$/, '');
  const dialogSelector = 'dialog,[role=dialog],[aria-modal=true],.el-dialog,.ant-modal,.modal.show';
  const labelsSelector = 'label,th,dt,span,strong,b,p,div,td,h1,h2,h3,h4';
  const labelText = node => normalize(node?.textContent);
  const visible = node => node.getClientRects().length && getComputedStyle(node).visibility === 'visible';
  const fieldValue = field => String(field.value ?? field.textContent ?? '');
  let active = null, popup = null, list = null, highlighted = -1, values = [], requested = '', sequence = 0;
  let composing = false;
  const documentKey = globalThis.crypto.randomUUID();
  const graphemeSegmenter = typeof Intl.Segmenter === 'function' ? new Intl.Segmenter('ko') : null;

  function identify(field) {
    if (!(field instanceof HTMLElement) || !field.matches('input,textarea,[contenteditable=true][role=textbox]') ||
        (field instanceof HTMLInputElement && !inputTypes.test(field.type)) ||
        field.matches(':disabled,[readonly],[aria-readonly=true],[aria-disabled=true]') || !visible(field)) return '';
    const scope = field.closest(dialogSelector) || document.body;
    if (!scope) return '';
    const labels = [...scope.querySelectorAll(labelsSelector)].flatMap(node => {
      const text = node.textContent.trim();
      if (!text || text.length > 45 || node.querySelector('input,textarea,select,[contenteditable],button')) return [];
      const key = normalize(text);
      if (!/[가-힣]/.test(key) || !visible(node) || [...node.children].some(child => labelText(child) === key)) return [];
      return [{ node, key }];
    });
    const keys = new Set(labels.map(label => label.key));
    if (![...keys].some(key => /^작업허가서(?:작성정보|작성|상세|등록|신규등록)$/.test(key)) &&
        !(keys.has('작업공정명') && (keys.has('작업일자') || keys.has('허가번호')))) return '';

    const idLabels = (field.getAttribute('aria-labelledby') || '').split(/\s+/)
      .map(id => labelText(document.getElementById(id))).filter(Boolean);
    const direct = [...Array.from(field.labels || [], labelText), ...idLabels, normalize(field.getAttribute('aria-label'))].filter(Boolean);
    const box = field.getBoundingClientRect();
    const middle = (box.top + box.bottom) / 2;
    const nearby = labels.filter(item => !field.contains(item.node)).map(item => ({ ...item, box: item.node.getBoundingClientRect() }));
    const adjacent = nearby.filter(item => item.box.right <= box.left + 2 &&
        box.left - item.box.right <= 620 && item.box.top - 4 <= middle && item.box.bottom + 4 >= middle)
      .sort((a, b) => b.box.right - a.box.right)[0]?.key;
    const above = nearby.filter(item => item.node.matches('label,th,dt,.el-form-item__label,.ant-form-item-label') &&
        item.box.bottom <= box.top && box.top - item.box.bottom < 96 &&
        item.box.left < box.right && item.box.right > box.left)
      .sort((a, b) => b.box.bottom - a.box.bottom)[0]?.key;
    const placeholder = normalize(field.getAttribute('placeholder'));
    const property = normalize(field.name || (/^(?:el-id-|:r|mui-|radix-|\d+$)/i.test(field.id) ? '' : field.id));
    const metadata = [...direct, adjacent, above, placeholder, property, normalize(field.autocomplete)].filter(Boolean);
    if (metadata.some(item => privateField.test(item) || /^(?:onetimecode|currentpassword|newpassword|ccnumber|cccsc|pin)$/.test(item))) return '';
    const key = [...direct, adjacent, above, placeholder, property].find(item => item &&
      item.length <= 120 && !/^(?:필수|입력|입력하세요|선택|선택하세요|검색|select|search|required)$/.test(item));
    return key || '';
  }

  function send(operation, field, value, id) {
    if (value.length <= 500) webview.postMessage(`${channel}:` + JSON.stringify({ operation, field, value, id }));
  }

  function clearPopup() {
    values = [];
    highlighted = -1;
    if (popup) popup.hidden = true;
  }

  function positionPopup() {
    if (!active || !popup || popup.hidden) return;
    const box = active.target.getBoundingClientRect();
    if (!active.target.isConnected || box.bottom < 0 || box.top > innerHeight || box.right < 0 || box.left > innerWidth) {
      clearPopup();
      return;
    }
    const width = Math.min(420, Math.max(230, box.width), innerWidth - 12);
    const below = innerHeight - box.bottom - 10, above = box.top - 10;
    const goAbove = below < list.scrollHeight + 8 && above > below;
    list.style.maxHeight = `${Math.max(0, goAbove ? above : below)}px`;
    Object.assign(popup.style, {
      width: `${width}px`, left: `${Math.max(6, Math.min(box.left, innerWidth - width - 6))}px`,
      top: `${goAbove ? Math.max(6, box.top - popup.offsetHeight - 4) : box.bottom + 4}px`
    });
  }

  function previewText(value) {
    const text = value.replace(/\s+/g, ' ').trim();
    const letters = graphemeSegmenter
      ? Array.from(graphemeSegmenter.segment(text), part => part.segment)
      : Array.from(text.normalize('NFC'));
    return letters.length > 10 ? letters.slice(0, 9).join('') + '…' : text;
  }

  function showPopup(items) {
    clearPopup();
    const maxLength = active.target.maxLength;
    values = items.filter(value => typeof value === 'string' && !(maxLength >= 0 && value.length > maxLength)).slice(0, 6);
    if (!values.length) return;
    if (!popup) {
      popup = document.createElement('div');
      Object.assign(popup.style, { position:'fixed', zIndex:'2147483647' });
      const shadow = popup.attachShadow({ mode:'open' });
      const style = document.createElement('style');
      style.textContent = 'div{box-sizing:border-box;overflow:auto;padding:4px;background:#fff;border:1px solid #d7e1ea;border-radius:8px;box-shadow:0 8px 22px #152d5230}button{display:block;box-sizing:border-box;width:100%;border:0;border-radius:5px;padding:8px 10px;text-align:left;color:#203246;background:#fff;font:14px "Malgun Gothic",system-ui,sans-serif;cursor:pointer;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}button:hover,button[aria-selected=true]{background:#e9f2ff}';
      list = document.createElement('div');
      list.setAttribute('role','listbox');
      list.setAttribute('aria-label','이전 입력 문구');
      shadow.append(style,list);
    }
    const container = active.target.closest('dialog[open]') || document.documentElement;
    if (popup.parentElement !== container) container.append(popup);
    list.style.maxHeight = '';
    list.replaceChildren(...values.map((value,index) => {
      const row = document.createElement('button');
      row.type = 'button';
      row.tabIndex = -1;
      row.textContent = previewText(value);
      row.title = value;
      row.setAttribute('role','option');
      row.setAttribute('aria-selected','false');
      row.addEventListener('pointerdown', event => event.preventDefault());
      row.addEventListener('click', event => { if (event.isTrusted) pick(index); });
      return row;
    }));
    popup.hidden = false;
    positionPopup();
  }

  function suggest() {
    clearPopup();
    requested = `${documentKey}-${++sequence}`;
    send('query', active.key, fieldValue(active.target).trim(), requested);
  }

  function save() {
    if (!active?.edited) return;
    const value = fieldValue(active.target).trim();
    if (value) send('save', active.key, value);
    active.edited = false;
  }

  function pick(index) {
    if (!active || !values[index]) return;
    const { target } = active, value = values[index];
    const setter = target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement
      ? Object.getOwnPropertyDescriptor(Object.getPrototypeOf(target),'value')?.set : null;
    if (setter) setter.call(target,value);
    else target.textContent = value;
    active.edited = true;
    save();
    requested = '';
    clearPopup();
    target.dispatchEvent(new Event('input',{ bubbles:true, composed:true }));
    target.dispatchEvent(new Event('change',{ bubbles:true }));
  }

  webview.addEventListener('message', event => {
    const data = event.data;
    if (data?.channel === channel && data.id === requested && Array.isArray(data.values) &&
        active?.target === document.activeElement && !composing) showPopup(data.values);
  });
  document.addEventListener('focusin', event => {
    if (!event.isTrusted) return;
    const key = identify(event.target);
    if (!key) return;
    active = { target:event.target, key, edited:false };
    composing = false;
    active.target.setAttribute('autocomplete','off');
    suggest();
  }, true);
  document.addEventListener('input', event => {
    if (!event.isTrusted || event.target !== active?.target) return;
    active.edited = true;
    if (!event.isComposing && !composing) suggest();
  }, true);
  document.addEventListener('compositionstart', event => {
    if (event.target === active?.target) { composing = true; requested = ''; clearPopup(); }
  }, true);
  document.addEventListener('compositionend', event => {
    if (event.target === active?.target) { composing = false; suggest(); }
  }, true);
  document.addEventListener('focusout', event => {
    if (event.target !== active?.target) return;
    save();
    active = null;
    requested = '';
    clearPopup();
  }, true);
  document.addEventListener('submit', save, true);
  window.addEventListener('pagehide', save);
  document.addEventListener('pointerup', event => {
    if (event.isTrusted && event.target === active?.target && !composing && (!popup || popup.hidden)) suggest();
  }, true);
  document.addEventListener('keydown', event => {
    if (!event.isTrusted || event.target !== active?.target || event.isComposing || composing || event.keyCode === 229) return;
    if (event.key === 'Escape' && (requested || values.length)) {
      requested = '';
      if (values.length) { event.preventDefault(); event.stopPropagation(); }
      clearPopup();
      return;
    }
    if (values.length && !event.altKey && !event.ctrlKey && !event.metaKey && ['ArrowDown','ArrowUp'].includes(event.key)) {
      event.preventDefault();
      event.stopPropagation();
      const step = event.key === 'ArrowDown' ? 1 : -1;
      highlighted = highlighted < 0 ? (step > 0 ? 0 : values.length - 1) : (highlighted + step + values.length) % values.length;
      Array.from(list.children).forEach((row,i) => row.setAttribute('aria-selected', String(i === highlighted)));
      list.children[highlighted]?.scrollIntoView({ block:'nearest' });
    } else if (event.key === 'Enter' && highlighted >= 0) {
      event.preventDefault();
      event.stopPropagation();
      pick(highlighted);
    } else if (event.key === 'Enter' && !(active.target instanceof HTMLTextAreaElement) && !active.target.isContentEditable) save();
  }, true);
  window.addEventListener('scroll', positionPopup, { capture:true, passive:true });
  window.addEventListener('resize', positionPopup);
})();
'@

$browserViewport.Add_SizeChanged({ Resize-BrowserCanvas })
Resize-BrowserCanvas

function Find-BrowserView($sender) {
 foreach ($page in $tabs.Controls) {
  $view = $page.Tag
  if ($view -eq $sender -or ($view.CoreWebView2 -and $view.CoreWebView2 -eq $sender)) { return $view }
 }
}

function Test-PermitHistoryOrigin([string]$url) {
 $uri = $null
 return ([Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -eq 'https' -and
         $uri.IsDefaultPort -and $uri.IdnHost -eq 'she-p.koreazinc.co.kr')
}

function Test-PermitWorkPhraseField([string]$field) {
 return ($field -match '작업|공사|공정|설비|정비|조치|위험|안전|내용|사항|비고|메모|업무|부서|장소|구역|위치|회사|업체|job|work|process|task|location|department|company|contractor|description|remarks|notes' -and
         $field -notmatch '일자|날짜|일시|시간|기간|작업일$|번호|연락|전화|이메일|명단|성명|이름|책임자|담당자|관리자|감독자|서명|작성자|신청인|인원|date|time|phone|email|contact|signature')
}

function Add-PermitPhraseToPalette([string]$text) {
 foreach ($phrase in $script:phrases) {
  if (([string]$phrase.Text).Trim() -eq $text) { return }
 }
 $title = [Globalization.StringInfo]::new(($text -replace '\s+',' ').Trim())
 $name = if ($title.LengthInTextElements -gt 32) { $title.SubstringByTextElements(0,31)+'…' } else { $title.String }
 $item = [pscustomobject]@{Name=$name;Text=$text;Pinned=$false;LastUsed=[datetime]::UtcNow.Ticks}
 $updated = @($script:phrases) + @($item)
 Save-Json $phraseFile $updated
 $script:phrases = $updated
 if ($palette.Visible) { Render-Phrases }
}

function Receive-PermitHistoryMessage($view,$sender,$message,[string]$text) {
 if (!$view -or $text.Length -gt 4096 -or !(Test-PermitHistoryOrigin $message.Source) -or
     !(Test-PermitHistoryOrigin ([string]$view.CoreWebView2.Source))) { return }
 $prefix = 'pmb-permit-history:'
 try { $request = ConvertFrom-Json ($text.Substring($prefix.Length)) -ErrorAction Stop } catch { return }
 $key = $request.field
 if ($key -isnot [string] -or $key -notmatch '^[a-z0-9가-힣_.:-]{1,120}$' -or
     $key -match '비밀번호|비번|패스워드|주민등록|외국인등록|생년월일|인증번호|계좌번호|카드번호|password|passwd|passcode|otp|token|secret|creditcard|birthdate|dateofbirth|socialsecurity') { return }
 if ($request.operation -cnotin @('query','save') -or $request.value -isnot [string] -or $request.value.Length -gt 500) { return }
 $value = $request.value.Trim()
 try {
  if ($null -eq $script:permitHistory) { $script:permitHistory = Load-Json $permitHistoryFile $null }
  if ($request.operation -ceq 'query') {
   if ($request.id -isnot [string] -or $request.id -notmatch '^[a-z0-9-]{1,60}$') { return }
   $needle = $value.Normalize([Text.NormalizationForm]::FormKC) -replace '\s+',''
   $values = @(foreach ($entry in ($script:permitHistory | Where-Object Field -ceq $key)) {
    $saved = [string]$entry.Text
    $candidate = $saved.Normalize([Text.NormalizationForm]::FormKC) -replace '\s+',''
    if ($saved -and $candidate.IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $saved }
   })
   $reply = @{channel='pmb-permit-history'; id=$request.id; values=@($values | Select-Object -First 6)}
   $sender.PostWebMessageAsJson((ConvertTo-Json -InputObject $reply -Depth 3 -Compress))
   return
  }
  if (!$value -or [regex]::IsMatch($value,'[\x00-\x08\x0b\x0c\x0e-\x1f]')) { return }
  $sameText = @($script:permitHistory | Where-Object Text -ceq $value)
  $previous = $sameText | Where-Object Field -ceq $key | Select-Object -First 1
  $uses = 1
  if ($previous) { $uses = [Math]::Min(3,1 + [Math]::Max(1,[int]$previous.Uses)) }
  $paletteSaved = [bool]($sameText | Where-Object { $_.PaletteSaved } | Select-Object -First 1)
  if (!$paletteSaved -and (Test-PermitWorkPhraseField $key) -and $value -match '[가-힣a-z]' -and
      $value -notmatch '@|https?://|(?<!\d)0\d{1,2}[- .]?\d{3,4}[- .]?\d{4}(?!\d)') {
   $totalUses = 1
   foreach ($entry in $sameText) {
    if (Test-PermitWorkPhraseField $entry.Field) { $totalUses += [Math]::Max(1,[int]$entry.Uses) }
   }
   if ($totalUses -ge 3) {
    try {
     Add-PermitPhraseToPalette $value
     $paletteSaved = $true
    } catch { $tooltips.SetToolTip($paletteButton,'자주 쓰는 문구를 팔레트에 저장할 수 없습니다.') }
   }
  }
  $count = 1
  $updated = @(
   [pscustomobject]@{Field=$key;Text=$value;Uses=$uses;PaletteSaved=$paletteSaved}
   foreach ($entry in $script:permitHistory) {
    if ($entry.Field -ceq $key) {
     if ($entry.Text -ceq $value -or $count -ge 30) { continue }
     $count++
    }
    $entry
   }
  )
  $updated = @($updated | Select-Object -First 600)
  Save-Json $permitHistoryFile $updated
  $script:permitHistory = $updated
 } catch { $tooltips.SetToolTip($fillButton,'작업허가서 입력 기록을 읽거나 저장할 수 없습니다.') }
}

function Get-ZoomHost([string]$url) {
 $uri = $null
 if ([Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('http','https')) { return $uri.IdnHost }
 return ''
}

function Save-SiteZoom([string]$site,[double]$factor) {
 if (!$site) { return }
 if ([Math]::Abs($factor - 1) -lt 0.001) {
  if (!$script:siteZoom.ContainsKey($site)) { return }
  $script:siteZoom.Remove($site)
 } else {
  if ($script:siteZoom.ContainsKey($site) -and [Math]::Abs($script:siteZoom[$site]-$factor) -lt 0.001) { return }
  $script:siteZoom[$site] = $factor
 }
 try {
  $entries = @(foreach ($key in $script:siteZoom.Keys) { @{Host=$key;Factor=$script:siteZoom[$key]} })
  Save-Json $zoomFile $entries
 } catch { $tooltips.SetToolTip($zoomResetButton,'현재 배율을 저장할 수 없습니다.') }
}

function Apply-BrowserZoom($view,[string]$url) {
 $site = Get-ZoomHost $url
 $view.Tag.ZoomHost = $site
 $factor = 1.0
 if ($site -and $script:siteZoom.ContainsKey($site)) { $factor = $script:siteZoom[$site] }
 if ([Math]::Abs($view.ZoomFactor-$factor) -gt 0.001) { $view.ZoomFactor = $factor }
}

function Sync-BrowserTab($view) {
 if (!$view -or !$view.Tag) { return }
 $title = [string]$view.CoreWebView2.DocumentTitle
 if (!$title) { $title = Get-ZoomHost ([string]$view.Source) }
 if (!$title) { $title = '새 탭' }
 if ($view.Tag.RememberLogin) { $title = '[로그인 기억] '+$title }
 $view.Tag.TitleButton.Text = $title
 $view.Tag.TitleButton.AccessibleName = $title
 $view.Tag.CloseButton.AccessibleName = "$title 탭 닫기"
 $tooltips.SetToolTip($view.Tag.TitleButton,$title)
 $tooltips.SetToolTip($view.Tag.CloseButton,"$title 탭 닫기")
 if ($view -eq $script:activeWeb) {
  if ($view.Source) { $address.Text = $view.Source.AbsoluteUri }
  $zoomResetButton.Text = ('{0:P0}' -f $view.ZoomFactor).Replace(' ','')
 }
}

function Register-BrowserTab($view,[switch]$RememberLogin) {
 $page = New-Object Windows.Forms.Panel
 $page.Size = [Drawing.Size]::new(148,26)
 $page.Margin = [Windows.Forms.Padding]::new(0,1,4,1)
 $page.Tag = $view
 $tabTitle = New-Button '새 탭' $page 0 0 119 26
 $tabTitle.AutoEllipsis = $true
 $tabTitle.UseMnemonic = $false
 $tabTitle.TextAlign = 'MiddleLeft'
 $tabTitle.Padding = [Windows.Forms.Padding]::new(5,0,0,0)
 $tabTitle.Tag = $view
 $tabTitle.Add_Click({ param($sender,$eventArgs) Set-ActiveWebView $sender.Tag })
 $tabClose = New-Button '×' $page 119 0 29 26
 $tabClose.Font = $tabCloseFont
 $tabClose.AccessibleName = '새 탭 닫기'
 $tabClose.Tag = $view
 $tooltips.SetToolTip($tabClose,'새 탭 닫기')
 $tabClose.Add_Click({ param($sender,$eventArgs) Close-BrowserTab $sender.Tag })
 $view.Tag = @{Page=$page;TitleButton=$tabTitle;CloseButton=$tabClose;Position=[Drawing.Point]::Empty;ZoomHost='';Loading=$false;RememberLogin=$RememberLogin.IsPresent;PermitFrames=[Collections.Generic.List[object]]::new()}
 $view.CoreWebView2.add_FrameCreated({
  param($sender,$e)
  $current = Find-BrowserView $sender
  if (!$current -or !$e.Frame) { return }
  $frames = $current.Tag.PermitFrames
  for ($i=$frames.Count-1;$i -ge 0;$i--) {
   try { if ($frames[$i].IsDestroyed()) { $frames.RemoveAt($i) } }
   catch { $frames.RemoveAt($i) }
  }
  $frames.Add($e.Frame)
  $e.Frame.add_WebMessageReceived({
   param($frame,$message)
   try { $text = $message.TryGetWebMessageAsString() } catch { return }
   if (!$text.StartsWith('pmb-permit-history:',[StringComparison]::Ordinal)) { return }
   foreach ($tab in $tabs.Controls) {
    if ($tab.Tag.Tag.PermitFrames.Contains($frame)) {
     Receive-PermitHistoryMessage $tab.Tag $frame $message $text
     return
    }
   }
  })
 })
 $tabs.Controls.Add($page)
 Finish-RibbonList $tabs -KeepPosition
 Resize-NavigationRow
 $view.add_NavigationCompleted({
  param($sender,$eventArgs)
  $current = Find-BrowserView $sender
  if (!$current) { return }
  $current.Tag.Loading = $false
  Sync-BrowserTab $current
 })
 $view.CoreWebView2.add_DocumentTitleChanged({
  param($sender,$eventArgs)
  Sync-BrowserTab (Find-BrowserView $sender)
 })
 $view.add_ZoomFactorChanged({
  param($sender,$eventArgs)
  $current = Find-BrowserView $sender
  if (!$current) { return }
  if (!$current.Tag.Loading -and (Get-ZoomHost ([string]$current.Source)) -eq $current.Tag.ZoomHost -and
      $current.ZoomFactor -ge 0.5 -and $current.ZoomFactor -le 2) {
   Save-SiteZoom $current.Tag.ZoomHost $current.ZoomFactor
  }
  if ($current -eq $script:activeWeb) { $zoomResetButton.Text = ('{0:P0}' -f $current.ZoomFactor).Replace(' ','') }
 })
 $view.CoreWebView2.add_NavigationStarting({
  param($sender,$navigation)
  $current = Find-BrowserView $sender
  if (!$current -or $navigation.Cancel) { return }
  if ($current.Tag.LookupCatalog -and $navigation.Uri -match '^https?://') {
   $current.Tag.LookupCatalog = ''
   if ($current -eq $script:activeWeb) { Resize-NavigationRow }
  }
  $current.Tag.Loading = $true
  Apply-BrowserZoom $current $navigation.Uri
  if ($current -eq $script:activeWeb) { Set-BrowserPageViewport $navigation.Uri }
 })
}

function Set-ActiveWebView($view) {
 if (!$view -or !$view.Tag) { return }
 $changed = $script:activeWeb -ne $view
 if ($changed) {
  $position = $browserViewport.AutoScrollPosition
  $script:activeWeb.Tag.Position = [Drawing.Point]::new(-$position.X,-$position.Y)
  $script:activeWeb.Hide()
  $script:activeWeb = $view
  $view.Show()
 }
 if ($view -ne $script:gptWeb -and !$view.Tag.RememberLogin) { $script:lastPrivateWeb = $view }
 Resize-NavigationRow
 foreach ($header in $tabs.Controls) {
  $tabState = $header.Tag.Tag
  $background = if ($tabState.RememberLogin) { if ($header.Tag -eq $view) { '#D4EEE1' } else { '#E6F3EC' } }
                elseif ($header.Tag -eq $view) { '#D9E7FA' } else { '#E8EDF4' }
  $tabState.TitleButton.BackColor = $background
  $tabState.CloseButton.BackColor = $background
 }
 $header = $view.Tag.Page
 $left = $tabs.Left + $header.Left
 $right = $left + $header.Width
 if ($left -lt 0) { Update-RibbonScroll $tabs.Tag $left }
 elseif ($right -gt $tabs.Tag.View.ClientSize.Width) {
  Update-RibbonScroll $tabs.Tag ($right - $tabs.Tag.View.ClientSize.Width)
 }
 if ($view.Source) { $address.Text = $view.Source.AbsoluteUri } else { $address.Clear() }
 Set-BrowserPageViewport ([string]$view.Source)
 if ($changed) {
  Apply-BrowserZoom $view ([string]$view.Source)
  $browserViewport.AutoScrollPosition = $view.Tag.Position
 }
 Sync-BrowserTab $view
}

function Set-CurrentBrowserZoom([int]$direction) {
 $view = $script:activeWeb
 if (!$view.CoreWebView2) { return }
 $factor = 1.0
 if ($direction) { $factor = [Math]::Round([Math]::Max(0.5,[Math]::Min(2.0,$view.ZoomFactor+$direction*0.1)),2) }
 $site = Get-ZoomHost ([string]$view.Source)
 Save-SiteZoom $site $factor
 $view.ZoomFactor = $factor
 Sync-BrowserTab $view
}

function Navigate-PrivatePage([string]$url) {
 $script:gptPendingUrl = ''
 $view = $script:lastPrivateWeb
 if (!$view) { Open-BrowserTab $url; return }
 Set-ActiveWebView $view
 Set-BrowserPageViewport $url
 $view.CoreWebView2.Navigate($url)
}

function Test-LoginTabAddress([string]$url) {
 $uri = $null
 return ([Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -and
         $uri.Scheme -eq 'https' -and $uri.Host -and !$uri.UserInfo)
}

function Test-LoginTabNavigation([string]$url) {
 return ((Test-LoginTabAddress $url) -or $url -eq 'about:blank' -or $url -match '^blob:https://')
}

function Initialize-BrowserTab($view,[switch]$RememberLogin,$webViewEnvironment = $null) {
 $properties = [Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties]::new()
 $properties.UserDataFolder = if ($RememberLogin) { $loginProfilePath } else { $webProfilePath }
 $properties.Language = 'ko-KR'
 $properties.IsInPrivateModeEnabled = !$RememberLogin
 $view.CreationProperties = $properties
 [void]$view.Handle
 $task = $view.EnsureCoreWebView2Async($webViewEnvironment)
 while (!$task.IsCompleted) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 }
 [void]$task.GetAwaiter().GetResult()
 $core = $view.CoreWebView2
 $task = $core.AddScriptToExecuteOnDocumentCreatedAsync($browserWheelScript+[Environment]::NewLine+$permitHistoryScript)
 while (!$task.IsCompleted) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 }
 [void]$task.GetAwaiter().GetResult()
 $core.Settings.AreDefaultContextMenusEnabled = $true
 $core.Settings.IsPasswordAutosaveEnabled = $RememberLogin.IsPresent
 if ($RememberLogin) {
  $core.Settings.IsGeneralAutofillEnabled = $false
  $core.add_NavigationStarting({
   param($sender,$navigation)
   if (!(Test-LoginTabNavigation $navigation.Uri)) { $navigation.Cancel = $true }
  })
 }
 $core.add_WebMessageReceived({
  param($sender,$message)
  try { $msg = $message.TryGetWebMessageAsString() } catch { return }
  if ($msg.StartsWith('pmb-permit-history:',[StringComparison]::Ordinal)) {
   Receive-PermitHistoryMessage (Find-BrowserView $sender) $sender $message $msg
   return
  }
  if ($sender -ne $script:activeWeb.CoreWebView2) { return }
  if ($msg -match '^pmb-wheel:([xy]):(-?[0-9]{1,4})$') {
   Move-BrowserViewport $Matches[1] ([int]$Matches[2])
   return
  }
  if (!$script:activeWeb.Tag.RememberLogin -and $msg -match '^https?://') { Navigate $msg }
 })
 $core.add_NewWindowRequested({
  param($sender,$request)
  $opener = Find-BrowserView $sender
  if ($opener -and $opener.Tag.RememberLogin) {
   $request.Handled = $true
   if (!$request.IsUserInitiated -or !(Test-LoginTabNavigation $request.Uri)) { return }
   $deferral = $request.GetDeferral()
   try {
    [void]$form.BeginInvoke([Action[object,object,object]]{
     param($popup,$completion,$webViewEnvironment)
     try { Open-BrowserTab -RememberLogin -PopupRequest $popup -WebViewEnvironment $webViewEnvironment }
     finally { $completion.Complete() }
    },[object[]]@($request,$deferral,$sender.Environment))
   } catch { $deferral.Complete() }
   return
  }
  if ($request.Uri -notmatch '^https?://') { return }
  $request.Handled = $true
  if (!$request.IsUserInitiated) { return }
  [void]$form.BeginInvoke([Action[string]]{ param($url) Open-BrowserTab $url },[object[]]@($request.Uri))
 })
 Register-BrowserTab $view -RememberLogin:$RememberLogin
}

function Open-BrowserTab([string]$url = '',[switch]$RememberLogin,$PopupRequest = $null,$WebViewEnvironment = $null,[string]$LocalHtml = '',[string]$LookupCatalog = '') {
 if (!$newTabButton.Enabled) { return }
 if ($RememberLogin -and $url -and !(Test-LoginTabAddress $url)) { return }
 if (!$RememberLogin -and $url -and ([Uri]$url).Host -in @('chatgpt.com','chat.openai.com') -and (Test-GptProfilePage $url)) {
  Open-GptPage $url
  return
 }
 $newTabButton.Enabled = $false
 $view = New-Object Microsoft.Web.WebView2.WinForms.WebView2
 $view.Dock = 'Fill'
 $view.Hide()
 $browserCanvas.Controls.Add($view)
 try {
  Initialize-BrowserTab $view -RememberLogin:$RememberLogin -WebViewEnvironment $WebViewEnvironment
  $view.Tag.LookupCatalog = $LookupCatalog
  if ($PopupRequest) { $PopupRequest.NewWindow = $view.CoreWebView2 }
  Set-ActiveWebView $view
  if ($PopupRequest) { return }
  if ($url) { Navigate $url }
  elseif ($RememberLogin) { [void]$address.Focus() }
  elseif ($LocalHtml) { $view.CoreWebView2.NavigateToString($LocalHtml) }
  else { $view.CoreWebView2.NavigateToString($script:homeHtml) }
 } catch {
  if ($view -ne $script:activeWeb) {
   if ($view.Tag) {
    $tabs.Controls.Remove($view.Tag.Page)
    $view.Tag.Page.Dispose()
    Finish-RibbonList $tabs -KeepPosition
    Resize-NavigationRow
   }
   $view.Dispose()
  }
  [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'새 탭')
 } finally { $newTabButton.Enabled = $true }
}

function Read-MaterialsLedger([string]$path) {
 $decoded = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path)) -ErrorAction Stop
 $rows = @($decoded)
 if (!$rows.Count) { throw '관리대장 파일에 품목이 없습니다.' }
 $itemMonths = @{}
 $primaryRows = @{}
 foreach ($row in $rows) {
  if ($row.month -notmatch '^20\d\d-(0[1-9]|1[0-2])$' -or [string]::IsNullOrWhiteSpace($row.item) -or
      $row.primary -isnot [bool] -or [string]::IsNullOrWhiteSpace($row.name)) {
   throw 'Materials-Ledger.json 형식이 올바르지 않습니다.'
  }
  $key = $row.month+':'+$row.item
  $itemMonths[$key] = $true
  if ($row.primary) {
   if ($primaryRows.ContainsKey($key)) { throw '같은 달에 기본 품목이 중복되어 있습니다.' }
   $primaryRows[$key] = $true
  }
  foreach ($field in @('opening','received','used')) {
   if ($null -ne $row.$field) { [void](Convert-MaterialsQuantity ([string]$row.$field)) }
  }
 }
 if ($itemMonths.Count -ne $primaryRows.Count) { throw '기본 품목이 없는 입출고 내역이 있습니다.' }
 $rows
}

function Convert-MaterialsQuantity([string]$text) {
 if ([string]::IsNullOrWhiteSpace($text)) { return $null }
 [decimal]$quantity = 0
 $style = [Globalization.NumberStyles]'AllowLeadingSign,AllowDecimalPoint'
 if (![decimal]::TryParse($text.Trim(),$style,[Globalization.CultureInfo]::InvariantCulture,[ref]$quantity)) {
  throw '수량은 숫자로 입력하세요. 소수점도 입력할 수 있습니다.'
 }
 $quantity
}

function Convert-MaterialsDate([string]$text,[string]$month) {
 if ([string]::IsNullOrWhiteSpace($text)) { return '' }
 $dates = foreach ($value in ($text -split ',')) {
  $candidate = $value.Trim()
  if ($candidate -match '^([0-9]{1,2})/([0-9]{1,2})$') {
   $candidate = '{0}-{1:00}-{2:00}' -f $month.Substring(0,4),[int]$Matches[1],[int]$Matches[2]
  }
  $parsed = [datetime]::MinValue
  if (![datetime]::TryParseExact($candidate,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,
       [Globalization.DateTimeStyles]::None,[ref]$parsed)) { throw '날짜는 YYYY-MM-DD 또는 월/일로 입력하세요.' }
  $parsed.ToString('yyyy-MM-dd')
 }
 $dates -join ', '
}

function Get-MaterialsBalance($rows) {
 $balance = @{}
 foreach ($row in $rows) {
  $balance[$row.item] = [decimal]$balance[$row.item] + [decimal]$row.opening + [decimal]$row.received - [decimal]$row.used
 }
 return $balance
}

function New-MaterialsLedgerRow($item,[string]$month,[bool]$primary,$opening) {
 [pscustomobject]@{
  item=$item.item; name=$item.name; spec=$item.spec; part=$item.part; month=$month; primary=$primary
  opening=$opening; received=$null; used=$null; date=''; order=''; note=''
 }
}

function Find-MaterialsLedgerFile($owner) {
 foreach ($directory in (Get-PersonalDownloadDirectories)) {
  $files = Get-ChildItem -LiteralPath $directory -Filter 'Materials-Ledger*.json' -File -ErrorAction SilentlyContinue |
   Where-Object { $_.Name -match '^Materials-Ledger(?: \(\d+\))?\.json$' } |
   Sort-Object LastWriteTimeUtc -Descending
  foreach ($file in $files) {
   try { $rows = @(Read-MaterialsLedger $file.FullName); return $rows } catch {}
  }
 }
 $picker = New-Object Windows.Forms.OpenFileDialog
 try {
  $picker.Title = '사급자재 관리대장 등록'
  $picker.Filter = '관리대장 파일 (*.json)|*.json'
  if ($picker.ShowDialog($owner) -eq 'OK') { Read-MaterialsLedger $picker.FileName }
 } finally { $picker.Dispose() }
}

function Get-MaterialsRowLabels($entry,$previousEntry) {
 $newCategory = !$previousEntry -or $previousEntry.name -ne $entry.name
 $newItem = $newCategory -or $previousEntry.item -ne $entry.item
 @{
  name = if ($newCategory) { $entry.name } else { '' }
  spec = if ($newItem) { $entry.spec } else { '' }
  part = if ($newItem) { $entry.part } else { '' }
 }
}

function Get-SelectedGridPrintRange($grid,[switch]$GroupMaterialsRows) {
 $cells = @($grid.SelectedCells)
 if (!$cells.Count) { throw '인쇄할 셀 영역을 먼저 선택하세요.' }
 $selected = @{}
 foreach ($cell in $cells) { $selected[('{0}:{1}' -f $cell.RowIndex,$cell.ColumnIndex)] = $true }
 $indices = @($cells.ColumnIndex | Sort-Object -Unique)
 $columns = @(foreach ($index in $indices) { $grid.Columns[$index] })
 $previousEntries = @{}
 $rows = @(foreach ($i in ($cells.RowIndex | Sort-Object -Unique)) {
  $row = $grid.Rows[$i]
  $entry = $row.Tag
  $selectedColumns = @{}
  $values = @(foreach ($index in $indices) {
   if (!$selected.ContainsKey(('{0}:{1}' -f $i,$index))) { ''; continue }
   $field = $grid.Columns[$index].Name
   $selectedColumns[$field] = $true
   $labels = if ($GroupMaterialsRows -and $entry) { Get-MaterialsRowLabels $entry $previousEntries[$field] } else { @{} }
   $previousEntries[$field] = $entry
   if ($labels.ContainsKey($field)) { [string]$labels[$field] }
   else { [string]$row.Cells[$index].FormattedValue }
  })
  [pscustomobject]@{ Cells=$values; Entry=$entry; SelectedColumns=$selectedColumns }
 })
 [pscustomobject]@{ Columns=$columns; Rows=$rows; GroupMaterialsRows=$GroupMaterialsRows.IsPresent }
}

function Show-SelectedGridPrintPreview($owner,$range,[string]$title,[switch]$PreviewFirst,[bool]$Landscape=$true) {
 $document = New-Object Drawing.Printing.PrintDocument
 $dialog = $null
 $preview = New-Object Windows.Forms.PrintPreviewDialog
 $font = New-Object Drawing.Font('Malgun Gothic',9)
 $heading = New-Object Drawing.Font('Malgun Gothic',15,[Drawing.FontStyle]::Bold)
 $style = New-Object Drawing.StringFormat
 $nameStyle = New-Object Drawing.StringFormat
 $line = New-Object Drawing.Pen([Drawing.Color]::LightGray)
 try {
  $document.DocumentName = $title
  if (!$PreviewFirst) {
   $dialog = New-Object Windows.Forms.PrintDialog
   $dialog.Document = $document
   $dialog.UseEXDialog = $true
   if ($dialog.ShowDialog($owner) -ne 'OK') { return }
  }
  $paper = $document.PrinterSettings.PaperSizes | Where-Object Kind -eq 'A4' | Select-Object -First 1
  if (!$paper) { throw 'A4 용지를 지원하는 프린터를 Windows 기본 프린터로 설정해 주세요.' }
  $document.DefaultPageSettings.PaperSize = $paper
  $document.DefaultPageSettings.Landscape = $Landscape
  $document.DefaultPageSettings.Margins = [Drawing.Printing.Margins]::new(32,32,32,32)
  $style.Trimming = [Drawing.StringTrimming]::EllipsisCharacter
  $nameStyle.Alignment = 'Center'
  $nameStyle.LineAlignment = 'Center'
  $nameStyle.Trimming = 'EllipsisCharacter'
  $columnWidth = ($range.Columns | Measure-Object -Property Width -Sum).Sum
  $page = @{ Next=0 }
  $document.Add_BeginPrint({ $page.Next = 0 })
  $document.Add_PrintPage({
   param($sender,$eventArgs)
   $graphics = $eventArgs.Graphics
   $bounds = $eventArgs.MarginBounds
   $graphics.DrawString($title,$heading,[Drawing.Brushes]::Black,[single]$bounds.Left,[single]$bounds.Top)
   $y = $bounds.Top + 37
   $widths = @(foreach ($col in $range.Columns) { [single]($bounds.Width*$col.Width/$columnWidth) })
   $x = [single]$bounds.Left
   for ($i=0; $i -lt $widths.Count; $i++) {
    $w = $widths[$i]
    $graphics.FillRectangle([Drawing.Brushes]::WhiteSmoke,$x,[single]$y,$w,[single]25)
    $graphics.DrawRectangle($line,$x,[single]$y,$w,[single]25)
    $rect = [Drawing.RectangleF]::new($x+4,$y+3,$w-8,20)
    $cellStyle = if ($range.Columns[$i].Name -eq 'name') { $nameStyle } else { $style }
    $graphics.DrawString($range.Columns[$i].HeaderText,$font,[Drawing.Brushes]::Black,$rect,$cellStyle)
    $x += $w
   }
   $y += 25
   $firstRow = $page.Next
   while ($page.Next -lt $range.Rows.Count) {
    $row = $range.Rows[$page.Next]
    $cells = @($row.Cells)
    if ($range.GroupMaterialsRows -and $page.Next -eq $firstRow) {
     $labels = Get-MaterialsRowLabels $row.Entry $null
     for ($i=0; $i -lt $range.Columns.Count; $i++) {
      $field = $range.Columns[$i].Name
      if ($row.SelectedColumns.ContainsKey($field) -and $labels.ContainsKey($field)) { $cells[$i] = [string]$labels[$field] }
     }
    }
    $height = 24
    for ($i=0; $i -lt $widths.Count; $i++) {
     $measured = $graphics.MeasureString($cells[$i],$font,[int]($widths[$i]-8))
     $height = [Math]::Max($height,[Math]::Ceiling($measured.Height)+8)
    }
    $height = [Math]::Min($height,$bounds.Height-62)
    if ($y+$height -gt $bounds.Bottom) { break }
    $x = [single]$bounds.Left
    for ($i=0; $i -lt $widths.Count; $i++) {
     $w = $widths[$i]
     $graphics.DrawRectangle($line,$x,[single]$y,$w,[single]$height)
     $rect = [Drawing.RectangleF]::new($x+4,$y+4,$w-8,$height-8)
     $cellStyle = if ($range.Columns[$i].Name -eq 'name') { $nameStyle } else { $style }
     $graphics.DrawString($cells[$i],$font,[Drawing.Brushes]::Black,$rect,$cellStyle)
     $x += $w
    }
    $y += $height
    $page.Next++
   }
   $eventArgs.HasMorePages = $page.Next -lt $range.Rows.Count
  })
  $preview.Document = $document
  $preview.Text = $title+' · A4 인쇄 미리보기'
  $preview.WindowState = 'Maximized'
  [void]$preview.ShowDialog($owner)
 } finally {
  $preview.Dispose()
  if ($dialog) { $dialog.Dispose() }
  $document.Dispose()
  $line.Dispose()
  $nameStyle.Dispose()
  $style.Dispose()
  $heading.Dispose()
  $font.Dispose()
 }
}

function Convert-MaterialsExcelText($value) {
 return (([string]$value -replace '\s+',' ').Trim())
}

function Get-MaterialsTemplateLayout($values,[string]$year) {
 $months = @{}
 for ($col=4; $col -le $values.GetUpperBound(1)-6; $col+=7) {
  $header = Convert-MaterialsExcelText $values[5,$col]
  if ($header -match ('^'+$year+'년\s*(\d{1,2})월$') -and
      (Convert-MaterialsExcelText $values[6,$col]) -eq '이월' -and
      (Convert-MaterialsExcelText $values[6,($col+4)]) -eq '오더번호') {
   $months[('{0}-{1:00}' -f $year,[int]$Matches[1])] = $col
  }
 }
 if (!$months.Count) { throw ($year+'년 시트에서 원본 월별 양식을 찾을 수 없습니다.') }
 $last = $values.GetUpperBound(0)
 while ($last -gt 6 -and !$values[$last,1] -and !$values[$last,2] -and !$values[$last,3]) { $last-- }
 $items = @{}
 $totals = [Collections.Generic.List[object]]::new()
 $category = ''
 $categoryStart = 0
 $current = $null
 for ($row=7; $row -le $last; $row++) {
  $name = Convert-MaterialsExcelText $values[$row,1]
  $spec = Convert-MaterialsExcelText $values[$row,2]
  $part = Convert-MaterialsExcelText $values[$row,3]
  $partKey = $part -replace '\s',''
  if ($partKey -eq '합계') {
   if ($categoryStart) { $totals.Add([pscustomobject]@{ First=$categoryStart; Last=$row-1; Row=$row }) }
   $categoryStart = 0
   $current = $null
   continue
  }
  if ($name) { $category = $name }
  if ($spec -or $partKey) {
   $key = if ($partKey) { $partKey } else { $category+'|'+$spec }
   if ($items.ContainsKey($key)) { throw ($year+'년 원본에서 같은 품번이 중복됩니다. '+$key) }
   if (!$categoryStart) { $categoryStart = $row }
   $current = [pscustomobject]@{ First=$row; Last=$row; CategoryStart=$categoryStart }
   $items[$key] = $current
  } elseif ($current) {
   $current.Last = $row
  }
 }
 [pscustomobject]@{ Months=$months; Items=$items; Totals=$totals; Last=$last }
}

function Get-MaterialsExcelSlots($values,$itemLayout,[int]$column) {
 $occupied = [Collections.Generic.List[int]]::new()
 $free = [Collections.Generic.List[int]]::new()
 for ($row=$itemLayout.First+1; $row -le $itemLayout.Last; $row++) {
  $hasData = $false
  foreach ($offset in @(0,1,2,4,5,6)) {
   if ($null -ne $values[$row,($column+$offset)]) { $hasData = $true; break }
  }
  if ($hasData) { $occupied.Add($row) } else { $free.Add($row) }
 }
 $itemLayout.First
 $occupied.ToArray()
 $free.ToArray()
}

function Get-MaterialsExcelCellValue([string]$field,$oldValue,$newValue,[string]$month,[bool]$date1904) {
 if ($field -in @('opening','received','used')) {
  if (($null -eq $newValue -and $null -eq $oldValue) -or
      ($null -ne $newValue -and $null -ne $oldValue -and [decimal]$newValue -eq [decimal]$oldValue)) { return }
  return @{ Value=$(if ($null -ne $newValue) { [double]$newValue }) }
 }
 $desired = [string]$newValue
 if ((Convert-MaterialsExcelText $oldValue) -ceq $desired) { return }
 if ($field -eq 'date') {
  $date = [datetime]::MinValue
  if ([datetime]::TryParseExact($desired,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,
       [Globalization.DateTimeStyles]::None,[ref]$date)) {
   $serial = $date.ToOADate()
   if ($date1904) { $serial -= 1462 }
   if ($oldValue -is [ValueType] -and [double]$oldValue -eq $serial) { return }
   if ($oldValue -is [string]) {
    try { if ((Convert-MaterialsDate $oldValue $month) -ceq $desired) { return } } catch {}
   }
   return @{ Value=[double]$serial; Date=$true }
  }
 }
 return @{ Value=$(if ($desired) { "'"+$desired }) }
}

function Get-MaterialsExcelValues($sheet) {
 $used = $sheet.UsedRange
 $lastRow = $used.Row+$used.Rows.Count-1
 $lastCol = $used.Column+$used.Columns.Count-1
 $range = $sheet.Range($sheet.Cells.Item(1,1),$sheet.Cells.Item($lastRow,$lastCol))
 return ,$range.Value2
}

function Add-MaterialsExcelSlots($sheet,$itemLayout,[int]$extra) {
 $firstRow = [int]$itemLayout.First
 $lastRow = [int]$itemLayout.Last
 $categoryArea = $sheet.Cells.Item($firstRow,1).MergeArea
 $categoryFirst = $categoryArea.Row
 $categoryLast = $categoryFirst+$categoryArea.Rows.Count-1
 $insertRow = if ($lastRow -gt $firstRow) { $lastRow } else { $lastRow+1 }
 $insertEnd = $insertRow+$extra-1
 [void]$sheet.Range(('A{0}:A{1}' -f $insertRow,$insertEnd)).EntireRow.Insert(-4121,0)
 foreach ($column in 2..3) {
  $anchor = $sheet.Cells.Item($firstRow,$column)
  if ($anchor.MergeCells) { [void]$anchor.MergeArea.UnMerge() }
  [void]$sheet.Range($anchor,$sheet.Cells.Item($lastRow+$extra,$column)).Merge()
 }
 if ($insertRow -eq $categoryLast+1) {
  $anchor = $sheet.Cells.Item($categoryFirst,1)
  if ($anchor.MergeCells) { [void]$anchor.MergeArea.UnMerge() }
  [void]$sheet.Range($anchor,$sheet.Cells.Item($categoryLast+$extra,1)).Merge()
 }
}

function Update-MaterialsExcelSheet($sheet,$monthGroups,[string]$year,[bool]$date1904,[switch]$newYear) {
 $values = Get-MaterialsExcelValues $sheet
 $layout = Get-MaterialsTemplateLayout $values $year
 $groups = @{}
 $needed = @{}
 foreach ($monthGroup in $monthGroups) {
  $month = [string]$monthGroup.Name
  if (!$layout.Months.ContainsKey($month)) { throw ('원본 양식에 '+$month+' 열이 없습니다.') }
  $groups[$month] = @($monthGroup.Group | Group-Object item)
  foreach ($item in $groups[$month]) {
   if (!$layout.Items.ContainsKey($item.Name)) { throw ('원본 양식에 품목을 찾을 수 없습니다. '+$item.Name) }
   $needed[$item.Name] = [Math]::Max([int]$needed[$item.Name],$item.Count)
  }
 }
 if ($newYear) {
  foreach ($column in $layout.Months.Values) {
   foreach ($item in $layout.Items.Values) {
    [void]$sheet.Range($sheet.Cells.Item($item.First,$column),$sheet.Cells.Item($item.Last,$column+2)).ClearContents()
    [void]$sheet.Range($sheet.Cells.Item($item.First,$column+4),$sheet.Cells.Item($item.Last,$column+6)).ClearContents()
   }
  }
 }
 $expanded = @{}
 foreach ($key in ($needed.Keys | Sort-Object { $layout.Items[$_].First } -Descending)) {
  $item = $layout.Items[$key]
  $extra = $needed[$key]-($item.Last-$item.First+1)
  if ($extra -gt 0) {
   $expanded[$key] = $true
   Add-MaterialsExcelSlots $sheet $item $extra
  }
 }
 if ($expanded.Count -or $newYear) {
  $values = Get-MaterialsExcelValues $sheet
  $layout = Get-MaterialsTemplateLayout $values $year
 }
 $fields = @{ opening=0; received=1; used=2; order=4; date=5; note=6 }
 foreach ($month in ($groups.Keys | Sort-Object)) {
  $column = $layout.Months[$month]
  $affectedTotals = @{}
  foreach ($itemGroup in $groups[$month]) {
   $item = $layout.Items[$itemGroup.Name]
   $slots = @(Get-MaterialsExcelSlots $values $item $column)
   $entries = $itemGroup.Group
   if ($entries.Count -gt $slots.Count) { throw ('입출고 내역의 원본 위치를 만들 수 없습니다. '+$itemGroup.Name) }
   for ($i=0; $i -lt $entries.Count; $i++) {
    $entry = $entries[$i]
    $row = $slots[$i]
    foreach ($field in $fields.Keys) {
     $col = $column+$fields[$field]
     $oldValue = $values[$row,$col]
     if (!$newYear -and $field -eq 'opening' -and $null -eq $oldValue -and $entry.primary -and
         $null -eq $entry.received -and $null -eq $entry.used -and
         $null -ne $values[$row,($column+3)] -and $null -ne $entry.opening -and
         [decimal]$entry.opening -eq [decimal]$values[$row,($column+3)]) { continue }
     $change = Get-MaterialsExcelCellValue $field $oldValue $entry.$field $month $date1904
     if (!$change) { continue }
     $cell = $sheet.Cells.Item($row,$col)
     if ($null -eq $change.Value) {
      [void]$cell.ClearContents()
     } else {
      if ($change.Date -and $cell.NumberFormat -in @('General','@')) { $cell.NumberFormat = 'yyyy-mm-dd' }
      $cell.Value2 = $change.Value
     }
     if ($field -in @('opening','received','used') -and $entry.primary -and
         !$expanded.ContainsKey($itemGroup.Name) -and $item.First -eq $item.Last) {
      $stock = $sheet.Cells.Item($row,$column+3)
      if (!$stock.HasFormula) { $stock.FormulaR1C1 = '=RC[-3]+RC[-2]-RC[-1]' }
     }
    }
   }
   if ($expanded.ContainsKey($itemGroup.Name)) {
    $affectedTotals[$item.CategoryStart] = $true
    $sumRange = 'R{0}C{{0}}:R{1}C{{0}}' -f $item.First,$item.Last
    $formula = '=SUM('+($sumRange -f $column)+')+SUM('+($sumRange -f ($column+1))+')-SUM('+($sumRange -f ($column+2))+')'
    $sheet.Cells.Item($item.First,$column+3).FormulaR1C1 = $formula
   }
  }
  foreach ($total in $layout.Totals) {
   if (!$affectedTotals.ContainsKey($total.First)) { continue }
   for ($offset=0; $offset -lt 3; $offset++) {
    $col = $column+$offset
    $sheet.Cells.Item($total.Row,$col).FormulaR1C1 = ('=SUM(R{0}C{2}:R{1}C{2})' -f $total.First,$total.Last,$col)
   }
   $sheet.Cells.Item($total.Row,$column+3).FormulaR1C1 = '=RC[-3]+RC[-2]-RC[-1]'
  }
 }
 $nameColumn = $sheet.Range(('A7:A'+$layout.Last))
 $nameColumn.HorizontalAlignment = -4108
 $nameColumn.VerticalAlignment = -4108
}

function Export-MaterialsWorkbook($owner,$records,[string]$month,$status) {
 $ErrorActionPreference = 'Stop'
 $savedTemplate = Join-Path $root 'MaterialsTemplate.xlsx'
 $template = $savedTemplate
 if (![IO.File]::Exists($template)) {
  $picker = New-Object Windows.Forms.OpenFileDialog
  try {
   $picker.Title = '원본 사급자재 관리대장 선택'
   $picker.Filter = '원본 Excel 관리대장 (*.xlsx)|*.xlsx'
   $directories = @(Get-PersonalDownloadDirectories)
   if ($directories.Count) { $picker.InitialDirectory = $directories[0] }
   if ($picker.ShowDialog($owner) -ne 'OK') { return }
   $template = $picker.FileName
  } finally { $picker.Dispose() }
 }
 $picker = New-Object Windows.Forms.SaveFileDialog
 try {
  $picker.Title = '사급자재 관리대장 엑셀 사본 저장'
  $picker.Filter = 'Excel 통합 문서 (*.xlsx)|*.xlsx'
  $picker.FileName = '사급자재 관리대장 '+$month+'.xlsx'
  if ($picker.ShowDialog($owner) -ne 'OK') { return }
  $destination = $picker.FileName
 } finally { $picker.Dispose() }
 if ($destination -ieq $template -or $destination -ieq $savedTemplate) {
  throw '원본 양식과 다른 파일 이름을 선택하세요.'
 }
 $status.Text = '원본 엑셀 양식에 반영하고 있습니다.'
  [void]$owner.Update()
 $stage = Join-Path ([IO.Path]::GetDirectoryName($destination)) ('.pmb-'+[Guid]::NewGuid().ToString('N')+'.xlsx')
 $excel = $null
 $book = $null
 try {
  [IO.File]::Copy($template,$stage,$false)
  [IO.File]::SetAttributes($stage,[IO.FileAttributes]::Normal)
  try { $excel = New-Object -ComObject Excel.Application }
  catch { throw '엑셀로 내보내려면 Windows용 Microsoft Excel이 설치되어 있어야 합니다.' }
  $excel.DisplayAlerts = $false
  $excel.ScreenUpdating = $false
  $excel.EnableEvents = $false
  $excel.AutomationSecurity = 3
  $book = $excel.Workbooks.Open($stage,0,$false)
  if ($book.ReadOnly) { throw '엑셀 사본을 편집할 수 없습니다. 저장 위치를 확인하세요.' }
  $excel.Calculation = -4135
  $sheets = @{}
  foreach ($sheet in $book.Worksheets) {
   if ([string]$sheet.Name -match '^20\d{2}$') { $sheets[[string]$sheet.Name] = $sheet }
  }
  $originalLatest = $sheets.Keys | Sort-Object | Select-Object -Last 1
  if (!$originalLatest) { throw '원본 파일에서 연도별 사급자재 시트를 찾을 수 없습니다.' }
  foreach ($yearGroup in ($records | Group-Object { $_.month.Substring(0,4) })) {
   $year = [string]$yearGroup.Name
   $sheet = $sheets[$year]
   $newYear = !$sheet -and $year -gt $originalLatest
   if ($newYear) {
    $lastSheet = $book.Worksheets.Item($book.Worksheets.Count)
    [void]$sheets[$originalLatest].Copy([Type]::Missing,$lastSheet)
    $sheet = $book.Worksheets.Item($book.Worksheets.Count)
    $sheet.Name = $year
    $sheet.Cells.Item(2,1).Value2 = ($year+'. 사급자재 관리대장')
    for ($i=1; $i -le 12; $i++) {
     $sheet.Cells.Item(5,(4+($i-1)*7)).Value2 = ('{0}년 {1}월' -f $year,$i)
    }
    $sheets[$year] = $sheet
   }
   if (!$sheet) { throw ('원본 파일에 '+$year+'년 시트가 없습니다.') }
   Update-MaterialsExcelSheet $sheet @($yearGroup.Group | Group-Object month) $year ([bool]$book.Date1904) -newYear:$newYear
  }
  if ($sheets[$month.Substring(0,4)]) { [void]$sheets[$month.Substring(0,4)].Activate() }
  $excel.Calculation = -4105
  [void]$excel.Calculate()
  [void]$book.Save()
  [void]$book.Close($false)
  [void][Runtime.InteropServices.Marshal]::ReleaseComObject($book)
  $book = $null
  if ([IO.File]::Exists($destination)) { [IO.File]::Replace($stage,$destination,[NullString]::Value) }
  else { [IO.File]::Move($stage,$destination) }
  if (![IO.File]::Exists($savedTemplate)) {
   try { [IO.File]::Copy($template,$savedTemplate,$false) } catch {}
  }
  return $destination
 } finally {
  if ($book) {
   try { $book.Close($false) } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($book) }
  }
  if ($excel) {
   try { $excel.Quit() } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel) }
  }
  if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
 }
}

function Show-MaterialsLedger {
 $path = Join-Path $root 'materials-ledger.vault'
 $mutex = [Threading.Mutex]::new($false,'Local\PersonalMacroBrowser.MaterialsLedger')
 $locked = $false
 $dialog = $null
 $printerMenu = $null
 try {
  try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
  if (!$locked) { throw '다른 브라우저 창에서 사급자재 관리대장이 열려 있습니다.' }
  $records = Load-Json $path $null
  if (!$records.Count) {
   $records = @(Find-MaterialsLedgerFile $form)
   if (!$records.Count) { return }
   Save-Json $path $records
  }
  $state = @{ Records=[Collections.Generic.List[object]]::new(); Balances=@{}; Dirty=$false }
  $state.Records.AddRange([object[]]$records)
  $dialog = New-WorkLookupDialog '사급자재 관리대장' 1110 650
  $dialog.MinimumSize = [Drawing.Size]::new(710,450)
  $dialog.WindowState = 'Maximized'
  $dialog.KeyPreview = $true
  $period = New-WorkCombo $dialog 12 12 105 '조회 월'
  $searchBox = New-Object Windows.Forms.TextBox
  $searchBox.AccessibleName = '품명·규격·품번·오더 검색'
  $searchBox.SetBounds(125,13,120,26)
  $dialog.Controls.Add($searchBox)
  $nextMonth = New-Button '다음 달 추가' $dialog 252 11 90 29
  $add = New-Button '내역 추가' $dialog 347 11 72 29
  $save = New-Button '저장' $dialog 424 11 52 29 '#D9E7FA' '#234C77'
  $tooltips.SetToolTip($save,'관리대장 저장 (Ctrl+S)')
  $previewButton = New-Button 'A4 미리보기' $dialog 481 11 95 29 '#D9E7FA' '#234C77'
  $tooltips.SetToolTip($previewButton,'선택 영역 미리보기 (Ctrl+P) · 우클릭으로 프린터 선택')
  $export = New-Button '엑셀로 내보내기' $dialog 581 11 109 29 '#D9E7FA' '#234C77'
  $status = New-WorkStatus $dialog 47 ''
  $headers = @('품명','품목마스터','품번','이월','입고','사용','재고','오더번호','작업일자','비고')
  $fields = @('name','spec','part','opening','received','used','stock','order','date','note')
  $widths = @(140,174,106,66,66,66,69,135,118,160)
  $grid = New-WorkLookupGrid $dialog 77 557 $headers
  $grid.ReadOnly = $false
  $grid.MultiSelect = $true
  $grid.SelectionMode = 'CellSelect'
  $grid.AutoSizeColumnsMode = 'None'
  $grid.EditMode = 'EditOnKeystrokeOrF2'
  for ($i=0; $i -lt $fields.Count; $i++) {
   $grid.Columns[$i].Name = $fields[$i]
   $grid.Columns[$i].Width = $widths[$i]
   $grid.Columns[$i].ReadOnly = $fields[$i] -in @('name','spec','part','stock')
  }
  $grid.AlternatingRowsDefaultCellStyle.BackColor = '#F1F5FA'
  $grid.Columns['name'].DefaultCellStyle.Alignment = 'MiddleCenter'
  $grid.Columns['name'].HeaderCell.Style.Alignment = 'MiddleCenter'
  foreach ($index in 3..6) { $grid.Columns[$index].DefaultCellStyle.Alignment = 'MiddleRight' }
  $grid.Add_CellPainting({
   param($sender,$e)
   if ($e.RowIndex -lt 0 -or $e.ColumnIndex -lt 0 -or $e.ColumnIndex -gt 2) { return }
   $entry = $grid.Rows[$e.RowIndex].Tag
   if (!$entry) { return }
   $field = if ($e.ColumnIndex -eq 0) { 'name' } else { 'item' }
   if ($e.RowIndex -gt 0 -and $grid.Rows[$e.RowIndex-1].Tag.$field -eq $entry.$field) {
    $e.AdvancedBorderStyle.Top = 'None'
   }
   if ($e.RowIndex+1 -lt $grid.Rows.Count -and $grid.Rows[$e.RowIndex+1].Tag.$field -eq $entry.$field) {
    $e.AdvancedBorderStyle.Bottom = 'None'
   }
  })

  $render = {
   $month = [string]$period.SelectedItem
   $monthRows = @($state.Records | Where-Object month -eq $month)
   $state.Balances = Get-MaterialsBalance $monthRows
   $terms = $searchBox.Text.Trim() -split '\s+' | Where-Object { $_ }
   $grid.SuspendLayout()
   try {
    $grid.Rows.Clear()
    $previousEntry = $null
    $groupStart = 0
    foreach ($entry in $monthRows) {
     $text = ($entry.name,$entry.spec,$entry.part,$entry.order -join ' ')
     if (@($terms | Where-Object { $text.IndexOf($_,[StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count) { continue }
     $labels = Get-MaterialsRowLabels $entry $previousEntry
     if ($labels.name -and $previousEntry) {
      $middle = [int][Math]::Floor(($groupStart+$grid.Rows.Count-1)/2)
      $grid.Rows[$middle].Cells['name'].Value = $previousEntry.name
      $groupStart = $grid.Rows.Count
     }
     $stock = if ($entry.primary) { $state.Balances[$entry.item] }
     $index = $grid.Rows.Add([object[]]@('',$labels.spec,$labels.part,$entry.opening,$entry.received,
          $entry.used,$stock,$entry.order,$entry.date,$entry.note))
     $grid.Rows[$index].Tag = $entry
     $grid.Rows[$index].Cells['name'].Style.BackColor = '#E7EFF8'
     $grid.Rows[$index].Cells['name'].ToolTipText = $entry.name
     $grid.Rows[$index].Cells['spec'].ToolTipText = $entry.spec
     $grid.Rows[$index].Cells['part'].ToolTipText = $entry.part
     if (!$entry.primary) { $grid.Rows[$index].Cells['opening'].ReadOnly = $true }
     $previousEntry = $entry
    }
    if ($previousEntry) {
     $middle = [int][Math]::Floor(($groupStart+$grid.Rows.Count-1)/2)
     $grid.Rows[$middle].Cells['name'].Value = $previousEntry.name
    }
    $grid.ClearSelection()
   } finally { $grid.ResumeLayout() }
   $status.Text = ('{0}  ·  {1}줄  ·  셀을 선택한 뒤 A4 미리보기 또는 Ctrl+P' -f $month,$grid.Rows.Count)
   if ($state.Dirty) { $status.Text += '  ·  저장 전' }
  }

  $grid.Add_CellValidating({
   param($sender,$e)
   if ($e.RowIndex -lt 0) { return }
   $row = $grid.Rows[$e.RowIndex]
   if (!$row.Tag -or $row.Cells[$e.ColumnIndex].ReadOnly) { return }
   $field = $grid.Columns[$e.ColumnIndex].Name
   if ([string]$row.Tag.$field -ceq [string]$e.FormattedValue) { return }
   try {
    if ($field -in @('opening','received','used')) { [void](Convert-MaterialsQuantity $e.FormattedValue) }
    if ($field -eq 'date') { [void](Convert-MaterialsDate $e.FormattedValue $row.Tag.month) }
    $row.ErrorText = ''
   } catch { $row.ErrorText=$_.Exception.Message; $status.Text=$row.ErrorText; $e.Cancel=$true }
  })
  $grid.Add_CellEndEdit({
   param($sender,$e)
   if ($e.RowIndex -lt 0) { return }
   $row = $grid.Rows[$e.RowIndex]
   $field = $grid.Columns[$e.ColumnIndex].Name
   $entry = $row.Tag
   if (!$entry) { return }
   $row.ErrorText = ''
   $cell = $row.Cells[$e.ColumnIndex]
   $value = ([string]$cell.Value).Trim()
   if ([string]$entry.$field -ceq $value) { return }
   if ($field -in @('opening','received','used')) {
    $value = Convert-MaterialsQuantity $value
    $difference = [decimal]$value - [decimal]$entry.$field
    if ($field -eq 'used') { $difference = -$difference }
    $state.Balances[$entry.item] += $difference
    foreach ($peer in $grid.Rows) {
     if ($peer.Tag.primary -and $peer.Tag.item -eq $entry.item) {
      $peer.Cells['stock'].Value = $state.Balances[$entry.item]
     }
    }
   }
   if ($field -eq 'date') { $value = Convert-MaterialsDate $value $entry.month }
   $entry.$field = $value
   $cell.Value = $value
   $state.Dirty = $true
   $status.Text = '수정했습니다. 저장 버튼을 눌러 반영하세요.'
  })
  $period.Add_SelectedIndexChanged({ if ($grid.EndEdit()) { & $render } })
  $searchBox.Add_TextChanged({ if ($grid.EndEdit()) { & $render } })
  $add.Add_Click({
   if (!$grid.EndEdit()) { return }
   if (!$grid.CurrentRow -or !$grid.SelectedCells.Count) {
    $status.Text = '내역을 추가할 품목의 셀을 먼저 선택하세요.'
    return
   }
   $item = $grid.CurrentRow.Tag
   $record = New-MaterialsLedgerRow $item $item.month $false $null
   $insertAfter = $state.Records.LastIndexOf($item)
   while ($insertAfter+1 -lt $state.Records.Count -and
          $state.Records[$insertAfter+1].item -eq $item.item -and $state.Records[$insertAfter+1].month -eq $item.month) { $insertAfter++ }
   $state.Records.Insert($insertAfter+1,$record)
   $state.Dirty = $true
   $searchBox.Clear()
   & $render
   foreach ($row in $grid.Rows) {
    if ([object]::ReferenceEquals($row.Tag,$record)) {
     $grid.CurrentCell = $row.Cells['used']
     [void]$grid.BeginEdit($true)
     break
    }
   }
  })
  $nextMonth.Add_Click({
   if (!$grid.EndEdit()) { return }
   $latest = [string]$period.Items[$period.Items.Count-1]
   $next = [datetime]::ParseExact($latest+'-01','yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture).AddMonths(1).ToString('yyyy-MM')
   $recent = @($state.Records | Where-Object month -eq $latest)
   $balances = Get-MaterialsBalance $recent
   foreach ($item in $recent) {
    if ($item.primary) { $state.Records.Add((New-MaterialsLedgerRow $item $next $true $balances[$item.item])) }
   }
   $state.Dirty = $true
   [void]$period.Items.Add($next)
   $period.SelectedItem = $next
  })
  $commit = {
   if (!$grid.EndEdit()) { return $false }
   try {
    Save-Json $path $state.Records.ToArray()
    $state.Dirty = $false
    $status.Text = '관리대장에 저장했습니다.'
    return $true
   } catch {
    [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.GetBaseException().Message,'관리대장 저장')
    return $false
   }
  }
  $save.Add_Click({ [void](& $commit) })
  $previewSelection = {
   param([switch]$PreviewFirst)
   if (!$grid.EndEdit()) { return }
   try {
    $range = Get-SelectedGridPrintRange $grid -GroupMaterialsRows
    Show-SelectedGridPrintPreview $dialog $range ('사급자재 관리대장 '+$period.SelectedItem) -PreviewFirst:$PreviewFirst
   } catch { [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.GetBaseException().Message,'A4 인쇄') }
  }
  $previewButton.Add_Click({ & $previewSelection -PreviewFirst })
  $printerMenu = New-Object Windows.Forms.ContextMenuStrip
  $printerMenu.Items.Add('프린터 선택 후 인쇄').Add_Click({ & $previewSelection })
  $previewButton.ContextMenuStrip = $printerMenu
  $dialog.Add_KeyDown({
   param($sender,$eventArgs)
   if ($eventArgs.Modifiers -ne 'Control' -or $eventArgs.KeyCode -notin @('S','P')) { return }
   $eventArgs.Handled = $true
   $eventArgs.SuppressKeyPress = $true
   if ($eventArgs.KeyCode -eq 'P') { $previewButton.PerformClick() }
   else { $save.PerformClick() }
  })
  $export.Add_Click({
   if (!$grid.EndEdit()) { return }
   try {
    $exported = Export-MaterialsWorkbook $dialog $state.Records.ToArray() ([string]$period.SelectedItem) $status
    if ($exported) { $status.Text = '엑셀 사본을 저장했습니다.  '+$exported }
   } catch {
    $status.Text = '엑셀로 저장하지 못했습니다.'
    [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.GetBaseException().Message,'사급자재 엑셀 내보내기')
   }
  })
  $dialog.Add_FormClosing({
   param($sender,$eventArgs)
   if (!$grid.EndEdit()) { $eventArgs.Cancel=$true; return }
   if (!$state.Dirty) { return }
   $answer = [Windows.Forms.MessageBox]::Show($dialog,'수정한 사급자재 관리대장을 저장할까요?','관리대장 저장','YesNoCancel')
   if ($answer -eq 'Cancel' -or ($answer -eq 'Yes' -and !(& $commit))) { $eventArgs.Cancel=$true }
  })
  $months = @($records.month | Sort-Object -Unique)
  $period.Items.AddRange([object[]]$months)
  $period.SelectedIndex = $period.Items.Count-1
  [void]$dialog.ShowDialog($form)
 } catch {
  [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.GetBaseException().Message,'사급자재 관리대장')
 } finally {
  if ($dialog) { $dialog.Dispose() }
  if ($printerMenu) { $printerMenu.Dispose() }
  if ($locked) { $mutex.ReleaseMutex() }
  $mutex.Dispose()
 }
}

function Convert-FilterQuantity([string]$quantity) {
 $lines = @(foreach ($line in ($quantity -split '\r?\n')) {
  $original = $line.Trim()
  if (!$original) { continue }
  $normalized = $original.Normalize([Text.NormalizationForm]::FormKC)
  if ($normalized -match '^([0-9]+)\s*\+\s*([0-9]+)$') {
   [pscustomobject]@{ Large=$Matches[1]; Small=$Matches[2] }
  } elseif ($normalized -match '^([0-9]+)\s*/\s*([0-9]+)$') {
   [pscustomobject]@{ Large=($Matches[1]+'/'+$Matches[2]); Small='' }
  } else {
   [pscustomobject]@{ Large=$original; Small='' }
  }
 })
 @{
  Large = $lines.Large -join [Environment]::NewLine
  Small = if ($lines.Small -join '') { $lines.Small -join [Environment]::NewLine } else { '' }
 }
}

function Show-FilterCatalog {
 $dialog = New-WorkLookupDialog '필터 수량' 820 550
 $dialog.MinimumSize = [Drawing.Size]::new(640,380)
 $dialog.KeyPreview = $true
 try {
  $search = New-Object Windows.Forms.TextBox
  $search.SetBounds(12,13,260,26)
  $search.AccessibleName = '필터 부서·수량 검색'
  $dialog.Controls.Add($search)
  $print = New-Button 'A4 미리보기' $dialog 282 11 102 29 '#D9E7FA' '#234C77'
  $tooltips.SetToolTip($print,'선택 영역 A4 미리보기 (Ctrl+P)')
  $load = New-Button '목록 가져오기' $dialog 392 11 105 29
  [void](New-WorkStatus $dialog 47 '단위 EA')
  $status = New-WorkStatus $dialog 70 ''
  $grid = New-WorkLookupGrid $dialog 96 442 @('번호','부서명','큰필터','작은필터')
  $grid.MultiSelect = $true
  $grid.SelectionMode = 'CellSelect'
  $grid.AutoSizeRowsMode = 'AllCells'
  $names = @('number','department','large','small')
  $weights = @(8,58,17,17)
  for ($i=0; $i -lt $names.Count; $i++) {
   $grid.Columns[$i].Name = $names[$i]
   $grid.Columns[$i].FillWeight = $weights[$i]
  }
  foreach ($index in @(0,2,3)) {
   $grid.Columns[$index].DefaultCellStyle.Alignment = 'MiddleCenter'
   $grid.Columns[$index].HeaderCell.Style.Alignment = 'MiddleCenter'
  }
  $grid.DefaultCellStyle.WrapMode = 'True'
  $grid.AlternatingRowsDefaultCellStyle.BackColor = '#F1F5FA'

  $state = @{ Rows=@() }
  try { $state.Rows = @(Get-InventoryCatalog filter) }
  catch { [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.GetBaseException().Message,'필터 수량') }
  $render = {
   $words = $search.Text.Trim() -split '\s+' | Where-Object { $_ }
   $grid.SuspendLayout()
   try {
    $grid.Rows.Clear()
    foreach ($item in $state.Rows) {
     $text = '{0} {1} {2}' -f $item.number,$item.department,$item.quantity
     $text = $text -replace '[#,.\s]',''
     if (@($words | Where-Object { $text.IndexOf(($_ -replace '[#,.\s]',''),[StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count) { continue }
     $quantity = Convert-FilterQuantity $item.quantity
     [void]$grid.Rows.Add([object[]]@($item.number,$item.department,$quantity.Large,$quantity.Small))
    }
    $grid.ClearSelection()
   } finally { $grid.ResumeLayout() }
   $status.Text = if (!$state.Rows.Count) { '목록 가져오기에서 Filter-Catalog.json을 선택하세요.' }
                  else { '{0}개 부서  ·  인쇄할 셀을 선택한 뒤 Ctrl+P' -f $grid.Rows.Count }
  }
  $search.Add_TextChanged({ & $render })
  $load.Add_Click({
   try {
    $entries = @(Select-InventoryCatalogFile filter $dialog)
    if ($entries.Count) { $state.Rows = $entries; & $render }
   } catch { [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.GetBaseException().Message,'필터 수량') }
  })
  $print.Add_Click({
   try {
    $range = Get-SelectedGridPrintRange $grid
    Show-SelectedGridPrintPreview $dialog $range '부서별 필터 수량' -PreviewFirst -Landscape:$false
   } catch { [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.GetBaseException().Message,'A4 인쇄') }
  })
  $dialog.Add_KeyDown({
   param($sender,$e)
   if ($e.Modifiers -eq 'Control' -and $e.KeyCode -eq 'P') {
    $e.Handled = $true
    $e.SuppressKeyPress = $true
    $print.PerformClick()
   }
  })
  & $render
  [void]$dialog.ShowDialog($form)
 } finally { $dialog.Dispose() }
}

function New-InventoryLookupPage([string]$kind,$entries) {
 $definition = $inventoryCatalogs[$kind]
 $bearing = $kind -eq 'bearing'
 if ($bearing) {
  $filters = '<div class="filters" role="group" aria-label="장비 종류"><button type="button" data-category="motor" aria-pressed="true">모터 목록</button><button type="button" data-category="fan" aria-pressed="false">FAN 목록</button></div>'
  $columns = '<th scope="col">설치 위치</th><th scope="col">베어링 품번</th>'
 } else {
  $filters = ''
  $columns = '<th scope="col">조업부서</th><th scope="col" class="quantity">수량</th><th scope="col">품번</th><th scope="col">규격</th><th scope="col">비고</th>'
 }
 $rows = foreach ($entry in $entries) {
  $part = [Net.WebUtility]::HtmlEncode([string]$entry.partNumber)
  if ($bearing) {
   $location = [Net.WebUtility]::HtmlEncode([string]$entry.location)
   $displayPart = if ($part) { $part } elseif ($entry.status -eq 'not-applicable') { '해당 없음' } else { '미기재' }
   $category = [Net.WebUtility]::HtmlEncode([string]$entry.category)
   "<tr data-category=`"$category`"><td>$location</td><td class=`"number spec`">$displayPart</td></tr>"
   continue
  }
  $department = [Net.WebUtility]::HtmlEncode([string]$entry.department)
  $quantity = if ($entry.specification -eq '직결' -and $null -eq $entry.quantity) { '—' }
              elseif ($null -eq $entry.quantity) { '<span class="needs-check">확인 필요</span>' }
              else { [Net.WebUtility]::HtmlEncode([string]$entry.quantity) }
  if (!$part) { $part = '—' }
  $spec = [Net.WebUtility]::HtmlEncode([string]$entry.specification)
  $note = [Net.WebUtility]::HtmlEncode([string]$entry.note)
  "<tr><td>$department</td><td class=`"quantity`">$quantity</td><td class=`"number`">$part</td><td class=`"number spec`">$spec</td><td>$note</td></tr>"
 }
 $html = @'
<!doctype html>
<html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>__TITLE__</title>
<style>
:root{font-family:"Malgun Gothic","Segoe UI",sans-serif;color:#182a38;background:#f3f6fa;color-scheme:light}
*{box-sizing:border-box}body{margin:0}main{max-width:1120px;margin:auto;padding:clamp(16px,4vw,46px)}
h1{font-size:clamp(25px,4vw,34px);margin:0 0 20px;letter-spacing:-.055em}
label{display:block;margin:0 0 8px;font-weight:700}input{width:100%;font:inherit;color:inherit;padding:12px;border:1px solid #9eb4c4;border-radius:8px;background:#fff}
input:focus-visible{outline:2px solid #1b6555;outline-offset:2px}.status{color:#405663;font-size:14px;margin:13px 0}
.filters{display:flex;gap:8px;margin-bottom:18px}.filters button{font:inherit;color:#23435a;background:#fff;border:1px solid #9eb4c4;border-radius:8px;padding:8px 16px;cursor:pointer}.filters button[aria-pressed=true]{background:#175b4c;color:white;border-color:#175b4c}
.result{overflow:auto;max-height:65vh;border:1px solid #d5e1e7;border-radius:10px;background:white}
table{width:100%;min-width:580px;border-collapse:separate;border-spacing:0;font-size:14px;text-align:left}
th,td{padding:11px 14px;border-bottom:1px solid #e5edf1}th{background:#e7eef4;color:#243f52;position:sticky;top:0;z-index:1}
tbody tr:nth-child(even){background:#f7fafc}tbody tr:hover{background:#eaf5f1}
.quantity{text-align:center;white-space:nowrap}.number{font-variant-numeric:tabular-nums;white-space:nowrap}
.spec{color:#175b4c;font-weight:700}.needs-check{color:#884f18;font-weight:700}.hint{font-size:13px;color:#405663;margin:13px 0 0}
</style></head><body data-catalog="__FILE__"><main>
<h1>__TITLE__</h1>
__FILTERS__
<label for="query">__SEARCH__</label>
<input id="query" type="search" autocomplete="off" autofocus>
<p class="status" id="status" role="status" aria-live="polite"></p>
<div class="result" tabindex="0" aria-label="__TITLE__ 결과"><table>
<thead><tr>__COLUMNS__</tr></thead>
<tbody>__ROWS__</tbody></table></div>
<p class="hint">__HINT__</p>
<script>
const query = document.getElementById('query');
const status = document.getElementById('status');
const filters = Array.from(document.querySelectorAll('.filters button'));
let category = filters[0]?.dataset.category;
const normalize = text => text.normalize('NFKC').toLowerCase().replace(/[\s/,_.#\-‐‑–—]/g, '');
const entries = Array.from(document.querySelectorAll('tbody tr'), row => ({
  row,
  category: row.dataset.category,
  search: (filters.length ? [0, 1] : [0, 2, 3]).map(index => normalize(row.cells[index].textContent)).join(' ')
}));
function showMatches() {
  const terms = query.value.trim().split(/\s+/).map(normalize).filter(Boolean);
  let count = 0;
  for (const entry of entries) {
    const match = entry.category === category && terms.every(term => entry.search.includes(term));
    entry.row.hidden = !match;
    if (match) count++;
  }
  status.textContent = !entries.length ? `브라우저 상단의 목록 가져오기를 눌러 ${document.body.dataset.catalog}을 선택해 주세요.` :
    (count ? `${count}개 항목` : '일치하는 항목이 없습니다.');
}
for (const filter of filters) {
  filter.addEventListener('click', () => {
    category = filter.dataset.category;
    for (const button of filters) button.setAttribute('aria-pressed', String(button === filter));
    showMatches();
  });
}
query.addEventListener('input', showMatches);
showMatches();
</script></main></body></html>
'@
 $html = $html.Replace('__TITLE__',$definition.Title).Replace('__FILE__',$definition.File)
 $html = $html.Replace('__SEARCH__',$definition.Search).Replace('__HINT__',$definition.Hint)
 return $html.Replace('__FILTERS__',$filters).Replace('__COLUMNS__',$columns).Replace('__ROWS__',($rows -join [Environment]::NewLine))
}

function Read-InventoryCatalog([string]$kind,[string]$path) {
 $definition = $inventoryCatalogs[$kind]
 $decoded = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
 $entries = @($decoded)
 if (!$entries.Count) { throw '파일에 목록이 없습니다.' }
 $filterNumbers = [Collections.Generic.HashSet[int]]::new()
 foreach ($entry in $entries) {
  if ($kind -eq 'filter') {
   $number = 0
   if (![int]::TryParse([string]$entry.number,[ref]$number) -or $number -lt 1 -or !$filterNumbers.Add($number) -or
       [string]::IsNullOrWhiteSpace($entry.department) -or [string]::IsNullOrWhiteSpace($entry.quantity)) {
    throw '필터 수량 목록 형식이 올바르지 않습니다. Filter-Catalog.json을 선택하세요.'
   }
   continue
  }
  if ($kind -eq 'bearing') {
   if ([string]::IsNullOrWhiteSpace($entry.location) -or $entry.category -cnotin @('motor','fan') -or
       ($entry.partNumber -and $entry.partNumber -notmatch '^[A-Z0-9][A-Z0-9 /,.\-]*$')) {
    throw ('베어링 목록 형식이 올바르지 않습니다. '+$definition.File+'을 선택해 주세요.')
   }
   continue
  }
  $quantity = 0
  if ([string]::IsNullOrWhiteSpace($entry.department) -or [string]::IsNullOrWhiteSpace($entry.specification) -or
      ($entry.partNumber -and $entry.partNumber -notmatch '^\d+$') -or ($null -ne $entry.quantity -and
      (![int]::TryParse([string]$entry.quantity,[ref]$quantity) -or $quantity -lt 0))) {
   throw '벨트 목록 형식이 올바르지 않습니다. 저장한 Belt-Catalog.json을 선택해 주세요.'
  }
 }
 $entries
}

function Save-InventoryCatalog([string]$path,$entries) {
 [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
 $tempPath = $path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
 try {
  $json = ConvertTo-Json -InputObject @($entries) -Depth 4
  [IO.File]::WriteAllText($tempPath,$json,[Text.UTF8Encoding]::new($false))
  if ([IO.File]::Exists($path)) { [IO.File]::Replace($tempPath,$path,[NullString]::Value) }
  else { [IO.File]::Move($tempPath,$path) }
 } finally { if ([IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) } }
}

function Get-InventoryCatalog([string]$kind) {
 $definition = $inventoryCatalogs[$kind]
 $catalog = Join-Path $root $definition.File.ToLowerInvariant()
 if ([IO.File]::Exists($catalog)) { Read-InventoryCatalog $kind $catalog; return }
 $fileStem = [IO.Path]::GetFileNameWithoutExtension($definition.File)
 $downloadPattern = '^'+[regex]::Escape($fileStem)+'(?: \(\d+\))?\.json$'
 $downloads = foreach ($directory in (Get-PersonalDownloadDirectories)) {
  Get-ChildItem -LiteralPath $directory -Filter ($fileStem+'*.json') -File -ErrorAction SilentlyContinue |
   Where-Object { $_.Name -match $downloadPattern }
 }
 foreach ($file in ($downloads | Sort-Object LastWriteTimeUtc -Descending)) {
  try { $entries = @(Read-InventoryCatalog $kind $file.FullName) } catch { continue }
  Save-InventoryCatalog $catalog $entries
  return $entries
 }
}

function Select-InventoryCatalogFile([string]$kind,$owner) {
 $definition = $inventoryCatalogs[$kind]
 $picker = New-Object Windows.Forms.OpenFileDialog
 try {
  $picker.Title = $definition.Title+' 목록 선택'
  $picker.Filter = '목록 파일 (*.json)|*.json'
  $directories = @(Get-PersonalDownloadDirectories)
  if ($directories.Count) { $picker.InitialDirectory = $directories[0] }
  if ($picker.ShowDialog($owner) -ne 'OK') { return }
  $entries = @(Read-InventoryCatalog $kind $picker.FileName)
  Save-InventoryCatalog (Join-Path $root $definition.File.ToLowerInvariant()) $entries
  $entries
 } finally { $picker.Dispose() }
}

function Import-InventoryCatalog([string]$kind) {
 try {
  $entries = @(Select-InventoryCatalogFile $kind $form)
  if ($entries.Count) { Show-InventoryLookup $kind }
 } catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.GetBaseException().Message,$inventoryCatalogs[$kind].Title) }
}

function Show-InventoryLookup([string]$kind) {
 $definition = $inventoryCatalogs[$kind]
 try {
  $entries = @(Get-InventoryCatalog $kind)
 } catch {
  [void][Windows.Forms.MessageBox]::Show($form,'저장한 목록을 읽지 못했습니다. 목록 가져오기에서 다시 등록할 수 있습니다.',$definition.Title)
  $entries = @()
 }
 try {
  $html = New-InventoryLookupPage $kind $entries
  foreach ($tab in $tabs.Controls) {
   $view = $tab.Tag
   if ($view.CoreWebView2 -and $view.Tag.LookupCatalog -eq $kind) {
    Set-ActiveWebView $view
    $view.CoreWebView2.NavigateToString($html)
    return
   }
  }
  Open-BrowserTab -LocalHtml $html -LookupCatalog $kind
 } catch { [void][Windows.Forms.MessageBox]::Show($form,'목록을 열 수 없습니다. '+$_.Exception.GetBaseException().Message,$definition.Title) }
}

function Close-BrowserTab($view) {
 if (!$view -or !$view.Tag -or !$tabs.Controls.Contains($view.Tag.Page)) { return }
 if ($tabs.Controls.Count -eq 1) {
  Open-BrowserTab
  if ($tabs.Controls.Count -eq 1) { return }
 }
 $header = $view.Tag.Page
 if ($view -eq $script:activeWeb) {
  $index = $tabs.Controls.GetChildIndex($header)
  $neighbor = if ($index -lt ($tabs.Controls.Count - 1)) { $index + 1 } else { $index - 1 }
  Set-ActiveWebView $tabs.Controls[$neighbor].Tag
 }
 $tabs.Controls.Remove($header)
 $header.Dispose()
 if ($view -eq $script:lastPrivateWeb) {
  $script:lastPrivateWeb = $null
  foreach ($remaining in $tabs.Controls) {
   if ($remaining.Tag -ne $script:gptWeb -and !$remaining.Tag.Tag.RememberLogin) { $script:lastPrivateWeb = $remaining.Tag; break }
  }
 }
 if ($view -eq $script:gptWeb) { $script:gptWeb = $null }
 $view.Dispose()
 Finish-RibbonList $tabs -KeepPosition
 Resize-NavigationRow
}

$newTabButton.Add_Click({ Open-BrowserTab })
$zoomDownButton.Add_Click({ Set-CurrentBrowserZoom -1 })
$zoomResetButton.Add_Click({ Set-CurrentBrowserZoom 0 })
$zoomUpButton.Add_Click({ Set-CurrentBrowserZoom 1 })
$captureButton.Add_Click({ Show-BrowserCapture })

function Test-GptProfilePage([string]$url) {
 $uri = $null
 if (![Uri]::TryCreate($url,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or !$uri.IsDefaultPort) { return $false }
 return ($uri.Host -in @(
  'chatgpt.com','chat.openai.com','auth.openai.com','auth0.openai.com','login.openai.com',
  'accounts.google.com','login.microsoftonline.com','login.live.com','account.live.com','appleid.apple.com'
 ) -or $uri.Host.EndsWith('.oaiusercontent.com',[StringComparison]::OrdinalIgnoreCase))
}

function Open-GptPage([string]$url) {
 if ($script:gptWeb -and $script:gptWeb.CoreWebView2) {
  Set-ActiveWebView $script:gptWeb
  if (!$script:gptWeb.Source -or $script:gptWeb.Source.AbsoluteUri -ne $url) {
   $script:gptWeb.CoreWebView2.Navigate($url)
  }
  return
 }
 $script:gptPendingUrl = $url
 if ($script:gptInitializing) { return }
 if ($script:gptWeb) { $script:gptWeb.Dispose() }
 $view = New-Object Microsoft.Web.WebView2.WinForms.WebView2
 $script:gptWeb = $view
 $view.Dock = 'Fill'
 $view.Hide()
 $properties = [Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties]::new()
 $properties.UserDataFolder = Join-Path $root 'ChatGPTWebView'
 $properties.Language = 'ko-KR'
 $properties.IsInPrivateModeEnabled = $false
 $view.CreationProperties = $properties
 $browserCanvas.Controls.Add($view)
 $browserCanvas.Controls.SetChildIndex($view,0)
 $view.add_CoreWebView2InitializationCompleted({
  param($sender,$eventArgs)
  $script:gptInitializing = $false
  $target = $script:gptPendingUrl
  $script:gptPendingUrl = ''
  if (!$eventArgs.IsSuccess -or !$sender.CoreWebView2) {
   if ($target) { [void][Windows.Forms.MessageBox]::Show($form,'ChatGPT 화면을 초기화할 수 없습니다. GPT 버튼으로 다시 시도하세요.','GPT 대화 열기') }
   return
  }
  $core = $sender.CoreWebView2
  $core.Settings.IsPasswordAutosaveEnabled = $false
  $core.Settings.IsGeneralAutofillEnabled = $false
  $core.add_NavigationStarting({
   param($coreView,$navigation)
   if ((Test-GptProfilePage $navigation.Uri) -or $navigation.Uri -match '^(about:blank$|blob:)') { return }
   $navigation.Cancel = $true
   if ($script:activeWeb -eq $script:gptWeb -and $navigation.Uri -match '^https?://') { Navigate-PrivatePage $navigation.Uri }
  })
  $core.add_NewWindowRequested({
   param($coreView,$request)
   $request.Handled = $true
   if ($script:activeWeb -ne $script:gptWeb) { return }
   if ((Test-GptProfilePage $request.Uri) -or $request.Uri -match '^blob:') { $coreView.Navigate($request.Uri) }
   elseif ($request.Uri -match '^https?://') { Navigate-PrivatePage $request.Uri }
  })
  Register-BrowserTab $sender
  if ($target) { Open-GptPage $target }
 })
 try {
  $script:gptInitializing = $true
  [void]$view.Handle
  [void]$view.EnsureCoreWebView2Async($null)
 } catch {
  $script:gptInitializing = $false
  $script:gptPendingUrl = ''
  $view.Dispose()
  $script:gptWeb = $null
  throw
 }
}

function Navigate($url) {
 try {
  $absolute = Convert-Url $url
  $uri = [Uri]$absolute
  if ($script:activeWeb.Tag.RememberLogin -and (Test-LoginTabAddress $absolute)) {
   $script:activeWeb.CoreWebView2.Navigate($absolute)
   return
  }
  if (($uri.Host -in @('chatgpt.com','chat.openai.com') -or $script:activeWeb -eq $script:gptWeb) -and
      (Test-GptProfilePage $absolute)) {
   Open-GptPage $absolute
  } else { Navigate-PrivatePage $absolute }
 } catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'주소 확인') }
}
function Get-CaptureImageBounds($picture,$bitmap) {
 $scale = [Math]::Min($picture.ClientSize.Width/[double]$bitmap.Width,$picture.ClientSize.Height/[double]$bitmap.Height)
 $width = [int][Math]::Floor($bitmap.Width*$scale)
 $height = [int][Math]::Floor($bitmap.Height*$scale)
 return [Drawing.Rectangle]::new([int][Math]::Floor(($picture.ClientSize.Width-$width)/2),
  [int][Math]::Floor(($picture.ClientSize.Height-$height)/2),$width,$height)
}

function Get-CapturePoint($eventArgs,$bounds) {
 return [Drawing.Point]::new([Math]::Min($bounds.Right,[Math]::Max($bounds.Left,$eventArgs.X)),
  [Math]::Min($bounds.Bottom,[Math]::Max($bounds.Top,$eventArgs.Y)))
}

function Get-WorkImageName([datetime]$date,[string]$permit,[string]$kind,[string]$extension) {
 $clean = ($permit.Trim() -replace '[\x00-\x1f<>:"/\\|?*]','_').Trim([char[]]' .')
 if ($clean.Length -gt 64) { $clean = $clean.Substring(0,64).TrimEnd([char]'.') }
 $parts = @($date.ToString('yyyy-MM-dd'))
 if ($clean) { $parts += $clean }
 $parts += @($kind,(Get-Date -Format 'HHmmss-fff'))
 return ($parts -join '-')+$extension
}

function Show-BrowserCapture {
 $view = $script:activeWeb
 if (!$view.CoreWebView2 -or !$captureButton.Enabled) { return }
 $captureButton.Enabled = $false
 $stream = [IO.MemoryStream]::new()
 $bitmap = $null
 $dialog = $null
 try {
  $task = $view.CoreWebView2.CapturePreviewAsync([Microsoft.Web.WebView2.Core.CoreWebView2CapturePreviewImageFormat]::Png,$stream)
  while (!$task.IsCompleted) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 15 }
  [void]$task.GetAwaiter().GetResult()
  $stream.Position = 0
  $image = [Drawing.Image]::FromStream($stream)
  try { $bitmap = [Drawing.Bitmap]::new($image) } finally { $image.Dispose() }

  $dialog = New-Object Windows.Forms.Form
  $dialog.Text = '웹페이지 영역 캡처'
  $dialog.StartPosition = 'CenterParent'
  $dialog.FormBorderStyle = 'FixedDialog'
  $dialog.MaximizeBox = $false
  $dialog.MinimizeBox = $false
  $dialog.Font = $form.Font
  $area = [Windows.Forms.Screen]::FromControl($form).WorkingArea
  $width = [Math]::Min(1020,$area.Width-50)
  $height = [Math]::Min(760,$area.Height-70)
  $dialog.ClientSize = [Drawing.Size]::new($width,$height)
  $hint = New-Object Windows.Forms.Label
  $hint.Text = '캡처할 영역을 드래그하세요.'
  $hint.SetBounds(10,10,$width-20,21)
  $dialog.Controls.Add($hint)
  $picture = New-Object Windows.Forms.PictureBox
  $picture.SetBounds(10,35,$width-20,$height-118)
  $picture.Image = $bitmap
  $picture.SizeMode = 'Zoom'
  $picture.Cursor = [Windows.Forms.Cursors]::Cross
  $picture.BackColor = '#EAF0F5'
  $dialog.Controls.Add($picture)
  $fileFields = New-WorkImageFields $dialog ($height-75) $view
  $save = New-Button 'PNG 저장' $dialog ($width-120) ($height-38) 110 29 '#186751' 'White'
  $copy = New-Button '복사' $dialog ($width-208) ($height-38) 82 29
  $save.Enabled = $false
  $copy.Enabled = $false
  $bounds = Get-CaptureImageBounds $picture $bitmap
  $state = @{Pressed=$false;Start=[Drawing.Point]::Empty;Selection=[Drawing.Rectangle]::Empty}
  $picture.Add_MouseDown({
   param($sender,$e)
   if ($e.Button -ne 'Left' -or !$bounds.Contains($e.Location)) { return }
   $state.Pressed = $true
   $state.Start = Get-CapturePoint $e $bounds
   $state.Selection = [Drawing.Rectangle]::Empty
   $save.Enabled = $false
   $copy.Enabled = $false
   $picture.Capture = $true
   $picture.Invalidate()
  })
  $picture.Add_MouseMove({
   param($sender,$e)
   if (!$state.Pressed) { return }
   $point = Get-CapturePoint $e $bounds
   $state.Selection = [Drawing.Rectangle]::FromLTRB([Math]::Min($point.X,$state.Start.X),
    [Math]::Min($point.Y,$state.Start.Y),[Math]::Max($point.X,$state.Start.X),[Math]::Max($point.Y,$state.Start.Y))
   $picture.Invalidate()
  })
  $picture.Add_MouseUp({
   param($sender,$e)
   if (!$state.Pressed -or $e.Button -ne 'Left') { return }
   $state.Pressed = $false
   $picture.Capture = $false
   $save.Enabled = $state.Selection.Width -gt 0 -and $state.Selection.Height -gt 0
   $copy.Enabled = $save.Enabled
  })
  $picture.Add_Paint({
   param($sender,$e)
   if ($state.Selection.IsEmpty) { return }
   $pen = [Drawing.Pen]::new([Drawing.Color]::FromArgb(0,106,190),2)
   try { $e.Graphics.DrawRectangle($pen,$state.Selection) } finally { $pen.Dispose() }
  })
  $save.Tag = 'Save'
  $copy.Tag = 'Copy'
  $complete = {
   param($sender,$e)
   try {
    $selection = $state.Selection
    $left = [int][Math]::Floor(($selection.Left-$bounds.Left)*$bitmap.Width/[double]$bounds.Width)
    $top = [int][Math]::Floor(($selection.Top-$bounds.Top)*$bitmap.Height/[double]$bounds.Height)
    $right = [int][Math]::Ceiling(($selection.Right-$bounds.Left)*$bitmap.Width/[double]$bounds.Width)
    $bottom = [int][Math]::Ceiling(($selection.Bottom-$bounds.Top)*$bitmap.Height/[double]$bounds.Height)
    $region = [Drawing.Rectangle]::FromLTRB($left,$top,[Math]::Min($right,$bitmap.Width),[Math]::Min($bottom,$bitmap.Height))
    $crop = $bitmap.Clone($region,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
     if ($sender.Tag -eq 'Copy') {
      [Windows.Forms.Clipboard]::SetImage($crop)
      $hint.Text = '선택한 영역을 복사했습니다.'
     } else {
      $picker = New-Object Windows.Forms.SaveFileDialog
      try {
       $picker.Filter = 'PNG 이미지 (*.png)|*.png'
     $picker.FileName = Get-WorkImageName $fileFields.Date.Value $fileFields.Permit.Text '캡처' '.png'
       if ($picker.ShowDialog($dialog) -eq 'OK') {
        $crop.Save($picker.FileName,[Drawing.Imaging.ImageFormat]::Png)
        $dialog.Close()
       }
      } finally { $picker.Dispose() }
     }
    } finally { $crop.Dispose() }
   } catch { [void][Windows.Forms.MessageBox]::Show($dialog,$_.Exception.Message,'영역 캡처') }
  }
  $save.Add_Click($complete)
  $copy.Add_Click($complete)
  [void]$dialog.ShowDialog($form)
 } catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'영역 캡처') }
 finally {
  if ($dialog) { $dialog.Dispose() }
  if ($bitmap) { $bitmap.Dispose() }
  $stream.Dispose()
  $captureButton.Enabled = $true
 }
}

function Initialize-JsaComparison {
 if ('PmbWorkbookComparison' -as [type]) { return }
 Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem,System.Xml.Linq
 Add-Type -ReferencedAssemblies System.dll,System.Core.dll,System.IO.Compression.dll,System.IO.Compression.FileSystem.dll,System.Xml.dll,System.Xml.Linq.dll -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Xml;
using System.Xml.Linq;

public static class PmbWorkbookComparison
{
    private static readonly XNamespace Sheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
    private static readonly XNamespace Document = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private static readonly XNamespace Package = "http://schemas.openxmlformats.org/package/2006/relationships";
    private const char Separator = '\u001f';

    public sealed class Change
    {
        public string SheetName { get; set; }
        public string Address { get; set; }
        public string Before { get; set; }
        public string After { get; set; }
    }

    public static Change[] Compare(string original, string candidate)
    {
        bool ignored;
        var before = ReadCells(original, true, out ignored);
        var after = ReadCells(candidate, true, out ignored);
        var changes = new List<Change>();
        foreach (var key in before.Keys.Union(after.Keys, StringComparer.OrdinalIgnoreCase))
        {
            string oldValue, newValue;
            before.TryGetValue(key, out oldValue);
            after.TryGetValue(key, out newValue);
            if (oldValue == newValue) continue;
            var parts = key.Split(Separator);
            changes.Add(new Change { SheetName = parts[0], Address = parts[1], Before = oldValue, After = newValue });
        }
        return changes.ToArray();
    }

    public sealed class WorkValues
    {
        public Dictionary<string,string> Cells { get; set; }
        public bool Date1904 { get; set; }
    }

    public static WorkValues ReadValues(string path)
    {
        bool date1904;
        var cells = ReadCells(path, false, out date1904);
        return new WorkValues { Cells = cells, Date1904 = date1904 };
    }

    public static void SaveCrewCopy(string source, string target, string sheetName, string[] teams, string[] names)
    {
        if (teams.Length != names.Length || names.Length < 1 || names.Length > 6)
            throw new ArgumentException("참여자는 1명부터 6명까지 입력할 수 있습니다.");
        if (!string.Equals(Path.GetExtension(source), ".xlsx", StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(Path.GetExtension(target), ".xlsx", StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("참여자 사본은 .xlsx 형식을 사용해 주세요.");
        if (File.Exists(target)) throw new IOException("새 파일 이름을 선택해 주세요.");
        string temporary = Path.Combine(Path.GetDirectoryName(target), ".pmb-" + Guid.NewGuid().ToString("N") + ".xlsx");
        try
        {
            using (var input = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write))
                input.CopyTo(output);
            using (var archive = ZipFile.Open(temporary, ZipArchiveMode.Update))
            {
                var sheets = ReadWorksheetPaths(archive);
                string sheetPath;
                if (!sheets.TryGetValue(sheetName, out sheetPath)) throw new InvalidDataException("선택한 JSA 시트를 찾을 수 없습니다.");
                var sheet = ReadPart(archive, sheetPath);
                if (sheet.Root.Element(Sheet + "sheetProtection") != null)
                    throw new InvalidDataException("보호된 시트입니다. 편집 가능한 JSA 양식을 선택해 주세요.");
                var rows = sheet.Root.Element(Sheet + "sheetData").Elements(Sheet + "row")
                    .ToDictionary(r => (string)r.Attribute("r"));
                var cells = rows.Values.SelectMany(r => r.Elements(Sheet + "c"))
                    .ToDictionary(c => (string)c.Attribute("r"), StringComparer.OrdinalIgnoreCase);
                XElement signature;
                if (cells.Any(cell => IsSignatureCell(cell.Key) &&
                    (cell.Value.Element(Sheet + "f") != null || !string.IsNullOrWhiteSpace((string)cell.Value.Element(Sheet + "v")) ||
                     !string.IsNullOrWhiteSpace(ReadText(cell.Value.Element(Sheet + "is"))))))
                    throw new InvalidDataException("교육일지 서명 칸에 값이 있습니다. 서명 전 JSA 양식으로 새 사본을 만들어 주세요.");
                if (!cells.TryGetValue("K24", out signature))
                    throw new InvalidDataException("교육일지 양식을 찾을 수 없습니다.");
                var topTeams = new[] { "B7","N7","Z7","B9","N9","Z9" };
                var topNames = new[] { "H7","T7","AF7","H9","T9","AF9" };
                for (int i = 0; i < topNames.Length; i++)
                {
                    string team = i < teams.Length ? teams[i] : "";
                    string name = i < names.Length ? names[i] : "";
                    string row = (25 + i).ToString(System.Globalization.CultureInfo.InvariantCulture);
                    WriteParticipant(rows, cells, "D" + row, team, null);
                    WriteParticipant(rows, cells, "H" + row, name, null);
                    WriteParticipant(rows, cells, topTeams[i], team, "D" + row);
                    WriteParticipant(rows, cells, topNames[i], name, "H" + row);
                    foreach (var column in new[] { "O", "V", "AC", "AG" })
                        WriteParticipant(rows, cells, column + row, "", null);
                }
                archive.GetEntry(sheetPath).Delete();
                using (var stream = archive.CreateEntry(sheetPath, CompressionLevel.Optimal).Open())
                    sheet.Save(stream, SaveOptions.DisableFormatting);
            }
            File.Move(temporary, target);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }

    private static bool IsSignatureCell(string address)
    {
        return System.Text.RegularExpressions.Regex.IsMatch(address, "^(K|Y|AJ)(2[5-9]|3[01])$");
    }

    private static int ColumnNumber(string address)
    {
        int column = 0;
        foreach (char letter in address)
        {
            if (letter < 'A' || letter > 'Z') break;
            column = column * 26 + letter - 'A' + 1;
        }
        return column;
    }

    private static void WriteParticipant(Dictionary<string,XElement> rows, Dictionary<string,XElement> cells,
        string address, string value, string linkedCell)
    {
        XElement cell;
        if (!cells.TryGetValue(address, out cell))
        {
            if (string.IsNullOrEmpty(value)) return;
            int index = 0;
            while (index < address.Length && !char.IsDigit(address[index])) index++;
            var row = rows[address.Substring(index)];
            cell = new XElement(Sheet + "c", new XAttribute("r", address));
            var next = row.Elements(Sheet + "c").FirstOrDefault(c => ColumnNumber((string)c.Attribute("r")) > ColumnNumber(address));
            if (next == null) row.Add(cell); else next.AddBeforeSelf(cell);
            cells.Add(address, cell);
        }
        var formula = cell.Element(Sheet + "f");
        cell.Elements(Sheet + "v").Remove();
        cell.Elements(Sheet + "is").Remove();
        if (formula != null)
        {
            if (linkedCell == null || !string.Equals(formula.Value.Replace("$", ""), linkedCell, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException(address + " 셀이 다른 계산과 연결되어 있습니다. 다른 양식을 선택해 주세요.");
            cell.SetAttributeValue("t", "str");
            formula.AddAfterSelf(new XElement(Sheet + "v", value));
            return;
        }
        cell.SetAttributeValue("t", string.IsNullOrEmpty(value) ? null : "inlineStr");
        if (!string.IsNullOrEmpty(value))
            cell.AddFirst(new XElement(Sheet + "is", new XElement(Sheet + "t", value)));
    }

    private static XDocument ReadPart(ZipArchive archive, string path, bool optional = false)
    {
        var entry = archive.GetEntry(path);
        if (entry == null)
        {
            if (optional) return null;
            throw new InvalidDataException("엑셀 파일의 시트 정보를 찾을 수 없습니다.");
        }
        var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 40000000 };
        using (var stream = entry.Open())
        using (var reader = XmlReader.Create(stream, settings))
            return XDocument.Load(reader);
    }

    private static Dictionary<string,string> ReadWorksheetPaths(ZipArchive archive)
    {
        var paths = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        var book = ReadPart(archive, "xl/workbook.xml");
        var relationships = ReadPart(archive, "xl/_rels/workbook.xml.rels").Root
            .Elements(Package + "Relationship").ToDictionary(e => (string)e.Attribute("Id"));
        foreach (var sheet in book.Descendants(Sheet + "sheet"))
        {
            var relationship = relationships[(string)sheet.Attribute(Document + "id")];
            var relationType = (string)relationship.Attribute("Type");
            if (relationType == null || !relationType.EndsWith("/worksheet", StringComparison.Ordinal)) continue;
            var target = new Uri(new Uri("https://workbook.local/xl/workbook.xml"), (string)relationship.Attribute("Target"));
            if (target.Host != "workbook.local" || (string)relationship.Attribute("TargetMode") == "External")
                throw new InvalidDataException("외부 시트는 열 수 없습니다.");
            paths.Add((string)sheet.Attribute("name"), Uri.UnescapeDataString(target.AbsolutePath.TrimStart('/')));
        }
        return paths;
    }

    private static Dictionary<string,string> ReadCells(string path, bool includeFormula, out bool date1904)
    {
        var cells = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (var archive = new ZipArchive(file, ZipArchiveMode.Read))
        {
            var book = ReadPart(archive, "xl/workbook.xml");
            var properties = book.Root.Element(Sheet + "workbookPr");
            string dateMode = properties == null ? null : (string)properties.Attribute("date1904");
            date1904 = dateMode == "1" || dateMode == "true";
            var stringPart = ReadPart(archive, "xl/sharedStrings.xml", true);
            var strings = stringPart == null ? new string[0] : stringPart.Root.Elements(Sheet + "si").Select(ReadText).ToArray();
            foreach (var sheet in ReadWorksheetPaths(archive))
            {
                var worksheet = ReadPart(archive, sheet.Value);
                foreach (var cell in worksheet.Descendants(Sheet + "c"))
                {
                    string address = (string)cell.Attribute("r");
                    if (string.IsNullOrEmpty(address)) continue;
                    string type = (string)cell.Attribute("t");
                    string value = (string)cell.Element(Sheet + "v");
                    string formula = (string)cell.Element(Sheet + "f");
                    if (type == "s" && value != null) value = strings[int.Parse(value, System.Globalization.CultureInfo.InvariantCulture)];
                    if (type == "inlineStr") value = ReadText(cell.Element(Sheet + "is"));
                    if (includeFormula && !string.IsNullOrEmpty(formula))
                        value = "=" + formula + (string.IsNullOrEmpty(value) ? "" : "  →  " + value);
                    if (!includeFormula && type == "e") continue;
                    if (!string.IsNullOrEmpty(value)) cells[sheet.Key + Separator + address] = value;
                }
            }
        }
        return cells;
    }

    private static string ReadText(XElement node)
    {
        return node == null ? "" : string.Concat(node.Descendants(Sheet + "t")
            .Where(element => element.Parent.Name != Sheet + "rPh").Select(element => element.Value));
    }
}
'@
}

function Show-JsaComparison {
 try { Initialize-JsaComparison }
 catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'JSA 비교'); return }
 $dialog = New-Object Windows.Forms.Form
 $dialog.Text = 'JSA 수정 전후 비교'
 $dialog.ClientSize = [Drawing.Size]::new(900,483)
 $dialog.MinimumSize = [Drawing.Size]::new(620,372)
 $dialog.StartPosition = 'CenterParent'
 $dialog.Font = $form.Font
 $pickBefore = New-Button '수정 전 파일 선택' $dialog 12 10 144 28
 $pickAfter = New-Button '수정 후 파일 선택' $dialog 12 44 144 28
 $beforeLabel = New-Object Windows.Forms.Label
 $afterLabel = New-Object Windows.Forms.Label
 $beforeLabel.SetBounds(165,15,720,21)
 $afterLabel.SetBounds(165,49,720,21)
 foreach ($label in @($beforeLabel,$afterLabel)) { $label.Anchor = 'Top,Left,Right'; $dialog.Controls.Add($label) }
 $status = New-Object Windows.Forms.Label
 $status.SetBounds(12,80,870,20)
 $status.Text = '두 엑셀 파일을 선택하면 값과 수식이 달라진 셀이 표시됩니다.'
 $dialog.Controls.Add($status)
 $grid = New-Object Windows.Forms.DataGridView
 $grid.SetBounds(12,104,876,330)
 $grid.Anchor = 'Top,Bottom,Left,Right'
 $grid.ReadOnly = $true
 $grid.AllowUserToAddRows = $false
 $grid.RowHeadersVisible = $false
 $grid.AutoSizeColumnsMode = 'Fill'
 $grid.DefaultCellStyle.WrapMode = 'True'
 $grid.AutoSizeRowsMode = 'DisplayedCells'
 $grid.ClipboardCopyMode = 'EnableWithoutHeaderText'
 foreach ($field in @(@('Sheet','시트',85),@('Cell','셀',48),@('Old','수정 전',320),@('New','수정 후',320))) {
  $index = $grid.Columns.Add($field[0],$field[1])
  $grid.Columns[$index].FillWeight = $field[2]
 }
 $dialog.Controls.Add($grid)
 $save = New-Button '수정 후 파일 복사 저장' $dialog 716 442 172 30 '#186751' 'White'
 $save.Anchor = 'Bottom,Right'
 $save.Enabled = $false
 $state = @{Before='';After=''}
 $pickBefore.Tag = 'Before'
 $pickAfter.Tag = 'After'
 $pickWorkbook = {
  param($sender,$e)
  $picker = New-Object Windows.Forms.OpenFileDialog
  $picker.Filter = 'Excel 통합문서 (*.xlsx;*.xlsm)|*.xlsx;*.xlsm'
  try {
   if ($picker.ShowDialog($dialog) -ne 'OK') { return }
   $state[$sender.Tag] = $picker.FileName
   $beforeLabel.Text = $state.Before
   $afterLabel.Text = $state.After
   $grid.Rows.Clear()
   $save.Enabled = $false
   if (!$state.Before -or !$state.After) { return }
   $status.Text = '엑셀 셀을 비교하는 중입니다.'
   $dialog.Update()
   $changes = [PmbWorkbookComparison]::Compare($state.Before,$state.After)
   foreach ($change in $changes) {
    [void]$grid.Rows.Add([object[]]@($change.SheetName,$change.Address,$change.Before,$change.After))
   }
   $status.Text = '변경된 셀 {0}개' -f $changes.Length
   $save.Enabled = $true
  } catch { $status.Text = $_.Exception.GetBaseException().Message }
  finally { $picker.Dispose() }
 }
 $pickBefore.Add_Click($pickWorkbook)
 $pickAfter.Add_Click($pickWorkbook)
 $save.Add_Click({
  $picker = New-Object Windows.Forms.SaveFileDialog
  try {
   $extension = [IO.Path]::GetExtension($state.After)
   $picker.Filter = 'Excel 통합문서 (*'+$extension+')|*'+$extension
   $picker.FileName = [IO.Path]::GetFileNameWithoutExtension($state.After)+'-검토본'+$extension
   if ($picker.ShowDialog($dialog) -eq 'OK') {
    [IO.File]::Copy($state.After,$picker.FileName,$true)
    $status.Text = '검토한 파일을 저장했습니다.'
   }
  } catch { $status.Text = $_.Exception.GetBaseException().Message }
  finally { $picker.Dispose() }
 })
 try { [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function New-WorkLookupDialog([string]$caption,[int]$width,[int]$height) {
 $window = New-Object Windows.Forms.Form
 $window.Text = $caption
 $window.ClientSize = [Drawing.Size]::new($width,$height)
 $window.MinimumSize = $window.Size
 $window.StartPosition = 'CenterParent'
 $window.Font = $form.Font
 $window.BackColor = '#F3F6FA'
 return $window
}

function New-WorkLookupGrid($parent,[int]$top,[int]$height,[string[]]$columns) {
 $grid = New-Object Windows.Forms.DataGridView
 $grid.SetBounds(12,$top,($parent.ClientSize.Width-24),$height)
 $grid.Anchor = 'Top,Bottom,Left,Right'
 $grid.ReadOnly = $true
 $grid.MultiSelect = $false
 $grid.SelectionMode = 'FullRowSelect'
 $grid.AllowUserToAddRows = $false
 $grid.AllowUserToDeleteRows = $false
 $grid.AllowUserToResizeRows = $false
 $grid.RowHeadersVisible = $false
 $grid.AutoSizeColumnsMode = 'Fill'
 $grid.BackgroundColor = 'White'
 foreach ($column in $columns) {
  $index = $grid.Columns.Add($column,$column)
  $grid.Columns[$index].SortMode = 'NotSortable'
 }
 $parent.Controls.Add($grid)
 return $grid
}

function New-WorkStatus($parent,[int]$top,[string]$caption) {
 $label = New-Object Windows.Forms.Label
 $label.SetBounds(12,$top,($parent.ClientSize.Width-24),22)
 $label.Anchor = 'Top,Left,Right'
 $label.AutoEllipsis = $true
 $label.Text = $caption
 $parent.Controls.Add($label)
 return $label
}

function New-WorkCombo($owner,[int]$x,[int]$y,[int]$width,[string]$name) {
 $combo = New-Object Windows.Forms.ComboBox
 $combo.DropDownStyle = 'DropDownList'
 $combo.AccessibleName = $name
 $combo.SetBounds($x,$y,$width,25)
 $owner.Controls.Add($combo)
 return $combo
}

function Get-RibbonEditorRows($stored) {
 for ($sectionIndex=0;$sectionIndex -lt $ribbonSections.Count;$sectionIndex++) {
  $section = $ribbonSections[$sectionIndex]
  $placement = $stored | Where-Object Id -eq ('section-'+$section.Id) | Select-Object -First 1
  $defaults = @($script:ribbonTools | Where-Object Section -eq $section.Id)
  $rows = @(for ($toolIndex=0;$toolIndex -lt $defaults.Count;$toolIndex++) {
   $tool = $defaults[$toolIndex]
   $setting = $stored | Where-Object Id -eq $tool.Id | Select-Object -First 1
   $index = if ($setting) { [int]$setting.Order } else { 999+$toolIndex }
   [pscustomobject]@{ Id=$tool.Id; Tool=$tool; Order=$index; Hidden=[bool]($setting -and $setting.Hidden) }
  })
  [pscustomobject]@{
   Id=$section.Id; Label=$section.Label; Panel=$section.Panel
   Order=$(if($placement){[int]$placement.Order}else{$sectionIndex})
   Rows=@($rows | Sort-Object -Property Order)
  }
 }
}

function Position-RibbonGroups {
 if ($script:positioningRibbon) { return }
 $script:positioningRibbon = $true
 try {
  $catalogRow = @($beltListButton,$bearingListButton,$filterListButton)
  $actionRow = @($settingsButton,$lookupButton,$materialsButton)
  $buttons = $catalogRow + $actionRow
  $minimumWidths = @(78,90,82,48,48,76)
  $buttonHeight = 24
  for ($i=0; $i -lt $buttons.Count; $i++) {
   $button = $buttons[$i]
   $preferred = $button.GetPreferredSize([Drawing.Size]::Empty)
   $button.Width = [Math]::Max($minimumWidths[$i],$preferred.Width+12)
   $buttonHeight = [Math]::Max($buttonHeight,$preferred.Height+2)
  }
  $catalogWidth = 14 + ($catalogRow | Measure-Object -Property Width -Sum).Sum + 4*($catalogRow.Count-1)
  $actionWidth = 14 + ($actionRow | Measure-Object -Property Width -Sum).Sum + 4*($actionRow.Count-1)
  $groupWidth = [Math]::Max($catalogWidth,$actionWidth)
  $otherWidth = ($script:ribbonLayoutPanels | Measure-Object -Property Width -Sum).Sum
  $right = $ribbon.ClientSize.Width-4
  $separateRow = $right -lt ($otherWidth+$groupWidth+105)
  $rowHeight = [Math]::Max(54,2*$buttonHeight+6)
  if ($separateRow) {
   $singleWidth = 14 + ($buttons | Measure-Object -Property Width -Sum).Sum + 4*($buttons.Count-1)
   if ($singleWidth -le $right) {
    $groupWidth = $singleWidth
    $groupHeight = $buttonHeight+4
    $rows = ,$buttons
   } else {
    $groupHeight = $rowHeight
    $rows = @($catalogRow,$actionRow)
   }
   $settingsGroup.SetBounds(($right-$groupWidth),54,$groupWidth,$groupHeight)
   $ribbon.Height = 54+$groupHeight
  } else {
   $right -= $groupWidth
   $settingsGroup.SetBounds($right,0,$groupWidth,$rowHeight)
   $ribbon.Height = $rowHeight
   $rows = @($catalogRow,$actionRow)
  }
  $y = 2
  foreach ($row in $rows) {
   $x = 7
   foreach ($button in $row) {
    $button.SetBounds($x,$y,$button.Width,$buttonHeight)
    $x += $button.Width+4
   }
   $y += $buttonHeight+2
  }
  for ($i=$script:ribbonLayoutPanels.Count-1; $i -ge 0; $i--) {
   $panel = $script:ribbonLayoutPanels[$i]
   $right -= $panel.Width
   $panel.Left = $right
  }
  $favoritesGroup.Width = [Math]::Max(45,$right-$favoritesGroup.Left)
 } finally { $script:positioningRibbon = $false }
}

function Apply-RibbonSettings($stored) {
 $sections = @(Get-RibbonEditorRows $stored | Sort-Object Order)
 foreach ($menuItem in @($hiddenRibbonMenu.DropDownItems)) { $menuItem.Dispose() }
 $hiddenRibbonMenu.DropDownItems.Clear()
 $panels = [Collections.Generic.List[object]]::new()
 foreach ($section in $sections) {
  $x = 7
  foreach ($row in $section.Rows) {
   $tool = $row.Tool
   $tool.Button.Visible = !$row.Hidden
   if ($row.Hidden) {
    $menuItem = $hiddenRibbonMenu.DropDownItems.Add($tool.Label)
    $menuItem.Tag = $tool
    $menuItem.Add_Click({param($sender,$e) & ($sender.Tag.Action) $sender.Tag})
   } else {
    $tool.Button.Left = $x
    $x += $tool.Button.Width+4
   }
  }
  $section.Panel.Visible = $x -gt 7
  if ($x -gt 7) {
   $section.Panel.Width = [Math]::Max(90,$x+3)
   $panels.Add($section.Panel)
  }
 }
 $script:ribbonLayoutPanels = $panels.ToArray()
 Position-RibbonGroups
 $hiddenRibbonMenu.Visible = $hiddenRibbonMenu.DropDownItems.Count -gt 0
}

function New-RibbonEditorList($owner,[string]$name,[int]$x,[int]$width) {
 $list = New-Object Windows.Forms.ListBox
 $list.AccessibleName = $name
 $list.SetBounds($x,52,$width,178)
 $list.IntegralHeight = $false
 $owner.Controls.Add($list)
 return $list
}

function Show-RibbonEditor {
 $vault = Join-Path $root 'ribbon-layout.vault'
 $stored = @()
 try { $stored = Load-Json $vault $null } catch {}
 $dialog = New-WorkLookupDialog '리본 버튼 편집' 595 360
 [void](New-WorkStatus $dialog 12 '그룹과 버튼의 순서를 정하고, 메뉴에 둘 버튼을 선택하세요.')
 $sections = New-RibbonEditorList $dialog '그룹 순서' 12 184
 $tools = New-RibbonEditorList $dialog '버튼 순서 및 표시 위치' 211 367
 $sectionUp = New-Button '그룹 ↑' $dialog 12 238 83 28
 $sectionDown = New-Button '그룹 ↓' $dialog 103 238 83 28
 $toolUp = New-Button '버튼 ↑' $dialog 211 238 78 28
 $toolDown = New-Button '버튼 ↓' $dialog 295 238 78 28
 $showHide = New-Button '리본 / 메뉴 전환' $dialog 383 238 143 28
 $defaults = New-Button '기본 배치' $dialog 12 311 105 30
 $save = New-Button '배치 저장' $dialog 462 311 117 30 '#D9E7FA'
 $status = New-WorkStatus $dialog 280 '메뉴로 옮긴 버튼은 관리 → 조회 → 숨긴 리본 버튼에서 엽니다.'
 $state = @{ Sections=@(Get-RibbonEditorRows $stored | Sort-Object Order) }
 $refreshTools = {
  param([int]$selection=0)
  $tools.Items.Clear()
  if ($sections.SelectedIndex -lt 0) { return }
  foreach ($row in $state.Sections[$sections.SelectedIndex].Rows) {
   [void]$tools.Items.Add($(if($row.Hidden){'메뉴  ·  '+$row.Tool.Label}else{'리본  ·  '+$row.Tool.Label}))
  }
  if ($tools.Items.Count) { $tools.SelectedIndex = [Math]::Min($selection,$tools.Items.Count-1) }
 }
 $refreshSections = {
  param([int]$selection=0)
  $sections.Items.Clear()
  foreach ($section in $state.Sections) { [void]$sections.Items.Add($section.Label) }
  $sections.SelectedIndex = $selection
 }
 $sections.Add_SelectedIndexChanged({ & $refreshTools })
 $sectionUp.Tag = -1
 $sectionDown.Tag = 1
 $sectionMove = {
  param($sender,$e)
  $at = $sections.SelectedIndex
  $to = $at + $sender.Tag
  if ($at -lt 0 -or $to -lt 0 -or $to -ge $state.Sections.Count) { return }
  $item = $state.Sections[$at]
  $state.Sections[$at]=$state.Sections[$to]; $state.Sections[$to]=$item
  & $refreshSections $to
 }
 $sectionUp.Add_Click($sectionMove)
 $sectionDown.Add_Click($sectionMove)
 $toolUp.Tag = -1
 $toolDown.Tag = 1
 $toolMove = {
  param($sender,$e)
  if ($sections.SelectedIndex -lt 0) { return }
  $rows = $state.Sections[$sections.SelectedIndex].Rows
  $at = $tools.SelectedIndex
  $to = $at + $sender.Tag
  if ($at -lt 0 -or $to -lt 0 -or $to -ge $rows.Count) { return }
  $item=$rows[$at]
  $rows[$at]=$rows[$to]; $rows[$to]=$item
  & $refreshTools $to
 }
 $toolUp.Add_Click($toolMove)
 $toolDown.Add_Click($toolMove)
 $showHide.Add_Click({
  if ($sections.SelectedIndex -lt 0 -or $tools.SelectedIndex -lt 0) { return }
  $selected = $state.Sections[$sections.SelectedIndex].Rows[$tools.SelectedIndex]
  $selected.Hidden = !$selected.Hidden
  & $refreshTools $tools.SelectedIndex
 })
 $defaults.Add_Click({$state.Sections=@(Get-RibbonEditorRows @() | Sort-Object Order); & $refreshSections 0})
 $save.Add_Click({
  try {
   $next = @(for ($i=0;$i -lt $state.Sections.Count;$i++) {
    $section=$state.Sections[$i]
    [pscustomobject]@{Id=('section-'+$section.Id);Order=$i;Hidden=$false}
    for ($j=0;$j -lt $section.Rows.Count;$j++) {
     $row=$section.Rows[$j]
     [pscustomobject]@{Id=$row.Id;Order=$j;Hidden=$row.Hidden}
    }
   })
   Save-Json $vault $next
   Apply-RibbonSettings $next
   $dialog.Close()
  } catch { $status.Text=$_.Exception.GetBaseException().Message }
 })
 try { & $refreshSections 0; [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Show-WorkBundle([string]$preferred = '') {
 $dates = Get-WorkFormDates
 $extraHeight = 34 * [Math]::Max(0,$workForms.Count-3)
 $dialog = New-WorkLookupDialog '다음 근무일 양식 준비' 580 (260+$extraHeight)
 [void](New-WorkStatus $dialog 14 ('작업일 '+$dates.Work.ToString('yyyy-MM-dd')+'   ·   명일 계획 '+$dates.Plan.ToString('yyyy-MM-dd')))
 $status = New-WorkStatus $dialog (166+$extraHeight) '필요한 양식과 사용할 서식을 선택하세요.'
 $records = @()
 try { $records = Load-Json (Join-Path $root 'work-templates.vault') $null }
 catch { $status.Text = '등록한 양식 목록을 읽지 못했습니다. 기본 양식을 사용할 수 있습니다.' }
 $controls = @(for ($i=0;$i -lt $workForms.Count;$i++) {
  $descriptor = $workForms[$i]
  $y = 54+$i*34
  $check = New-Object Windows.Forms.CheckBox
  $check.Text = $descriptor.Title
  $check.Checked = $descriptor.Key -eq $preferred -or (!$preferred -and $descriptor.Key -ne 'equipment-plan')
  $check.SetBounds(12,$y,143,26)
  $dialog.Controls.Add($check)
  $combo = New-WorkCombo $dialog 163 $y 399 ($descriptor.Title+'에 사용할 서식')
  [void]$combo.Items.Add($(if($preferred){'기본 양식으로 새 사본'}else{'기존 작업일 파일 또는 기본 양식'}))
  $options = @($records | Where-Object Kind -eq $descriptor.Key | Sort-Object Name)
  foreach ($option in $options) { [void]$combo.Items.Add([string]$option.Name) }
  $combo.SelectedIndex = 0
  [pscustomobject]@{Check=$check;Combo=$combo;Options=$options;Descriptor=$descriptor}
 })
 $openFiles = New-Object Windows.Forms.CheckBox
 $openFiles.Text = '준비한 파일을 Excel에서 열기'
 $openFiles.Checked = $true
 $openFiles.SetBounds(12,(213+$extraHeight),282,27)
 $dialog.Controls.Add($openFiles)
 $prepare = New-Button '선택한 양식 준비' $dialog 412 (209+$extraHeight) 150 32 '#D9E7FA'
 $prepare.Add_Click({
  try {
   $jobs = @(foreach ($row in $controls) {
    if (!$row.Check.Checked) { continue }
    $template = ''
    if ($row.Combo.SelectedIndex -gt 0) { $template = [string]$row.Options[$row.Combo.SelectedIndex-1].Path }
    Get-WorkFormJob $row.Descriptor $dates.Work -NewCopy:([bool]$preferred) -CustomTemplate $template
   })
   if (!$jobs.Count) { $status.Text = '준비할 양식을 하나 이상 선택하세요.'; return }
   Open-DatedWorkForms $jobs $dates.Work $dates.Plan $openFiles.Checked
   $dialog.Close()
  } catch { $status.Text = $_.Exception.Message }
 })
 try { [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Show-NamedWorkTemplates {
 $vault = Join-Path $root 'work-templates.vault'
 try {
  Initialize-JsaComparison
  $records = Load-Json $vault $null
 } catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'작업별 양식 관리'); return }
 $dialog = New-WorkLookupDialog '작업별 양식 관리' 652 385
 $kind = New-WorkCombo $dialog 12 11 124 '양식 종류'
 foreach ($descriptor in $workForms) { [void]$kind.Items.Add($descriptor.Title) }
 $kind.SelectedIndex = 0
 $name = New-Object Windows.Forms.TextBox
 $name.SetBounds(146,11,278,25)
 $name.AccessibleName = '작업별 양식 이름'
 $name.MaxLength = 60
 $dialog.Controls.Add($name)
 $register = New-Button '엑셀 서식 등록' $dialog 435 9 140 28 '#D9E7FA'
 $status = New-WorkStatus $dialog 46 '종류를 선택하고 이름을 입력한 뒤 원본 .xlsx를 등록하세요.'
 $grid = New-WorkLookupGrid $dialog 76 252 @('종류','작업별 양식','등록한 파일')
 $state = @{ Records=$records }
 $refresh = {
  $grid.Rows.Clear()
  foreach ($entry in ($state.Records | Sort-Object Kind,Name)) {
   $descriptor = $workForms | Where-Object Key -eq $entry.Kind | Select-Object -First 1
   if (!$descriptor) { continue }
   [void]$grid.Rows.Add([object[]]@($descriptor.Title,$entry.Name,$entry.FileName))
  }
 }
 $register.Add_Click({
  $picker = New-Object Windows.Forms.OpenFileDialog
  try {
   if (!$name.Text.Trim()) { $status.Text='등록할 양식의 이름을 입력하세요.';return }
   $picker.Filter = 'Excel 양식 (*.xlsx)|*.xlsx'
   if ($picker.ShowDialog($dialog) -ne 'OK') { return }
   $descriptor = $workForms[$kind.SelectedIndex]
   $snapshot = [PmbWorkbookComparison]::ReadValues($picker.FileName)
   $entries = @(Get-WorkDocumentEntries $snapshot | Where-Object Kind -eq $descriptor.Label)
   if (!$entries.Count -and $descriptor.Key -ne 'equipment-plan') { throw '선택한 종류의 표준 양식 셀을 찾을 수 없습니다.' }
   if ($descriptor.Key -eq 'jsa' -and '일반JSA' -notin @(Get-JsaSheets $snapshot)) {
    throw '날짜를 연결할 일반JSA 시트가 포함된 양식을 선택하세요.'
   }
   $templateFolder = Join-Path $root 'CustomWorkTemplates'
   [void][IO.Directory]::CreateDirectory($templateFolder)
   $path = Join-Path $templateFolder ([guid]::NewGuid().ToString('N')+'.xlsx')
   [IO.File]::Copy($picker.FileName,$path,$false)
   $entryName = $name.Text.Trim()
   $next = @($state.Records | Where-Object { $_.Kind -ne $descriptor.Key -or $_.Name -ne $entryName })
   $next += [pscustomobject]@{ Kind=$descriptor.Key;Name=$entryName;Path=$path;FileName=[IO.Path]::GetFileName($picker.FileName) }
   try { Save-Json $vault $next } catch { [IO.File]::Delete($path); throw }
   $state.Records = $next
   & $refresh
   $status.Text = '등록했습니다. 양식 준비 창에서 선택할 수 있습니다.'
  } catch { $status.Text = $_.Exception.GetBaseException().Message }
  finally { $picker.Dispose() }
 })
 $openBundle = New-Button '양식 준비 열기' $dialog 12 340 138 29
 $openBundle.Anchor = 'Bottom,Left'
 $openBundle.Add_Click({ Show-WorkBundle })
 try { & $refresh; [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Select-WorkWorkbook($owner,[string]$caption,[string]$filter) {
 $picker = New-Object Windows.Forms.OpenFileDialog
 try {
  $picker.Title = $caption
  $picker.Filter = $filter
  if ($picker.ShowDialog($owner) -eq 'OK') { return $picker.FileName }
 } finally { $picker.Dispose() }
}

function Select-JsaSheet($owner,$snapshot,[string]$preferred='') {
 $names = @(Get-JsaSheets $snapshot | Sort-Object)
 if (!$names.Count) { throw '이 파일에서 JSA 시트를 찾을 수 없습니다.' }
 if ($names.Count -eq 1) { return $names[0] }
 $picker = New-WorkLookupDialog 'JSA 시트 선택' 358 116
 $choices = New-WorkCombo $picker 12 16 334 '작업에 사용할 JSA 시트'
 $choices.Items.AddRange([object[]]$names)
 if ($preferred -and $choices.Items.Contains($preferred)) { $choices.SelectedItem = $preferred }
 $ok = New-Button '선택' $picker 247 65 98 28 '#D9E7FA'
 $ok.Enabled = $choices.SelectedIndex -ge 0
 $ok.DialogResult = 'OK'
 $picker.AcceptButton = $ok
 $choices.Add_SelectedIndexChanged({$ok.Enabled=$choices.SelectedIndex -ge 0})
 try {
  if ($picker.ShowDialog($owner) -eq 'OK') { return [string]$choices.SelectedItem }
 } finally { $picker.Dispose() }
}

function Read-CrewRows($lines) {
 $members = @(foreach ($line in $lines) {
  if (!$line.Trim()) { continue }
  $pieces = $line -split '\|',3
  if ($pieces.Count -ne 2 -or !$pieces[0].Trim() -or !$pieces[1].Trim()) {
   throw '한 줄에 소속 | 이름 형식으로 입력하세요.'
  }
  [pscustomobject]@{ Team=$pieces[0].Trim(); Name=$pieces[1].Trim() }
 })
 if (!$members.Count -or $members.Count -gt 6) { throw '조에 참여자를 1명부터 6명까지 입력하세요.' }
 return $members
}

function Show-JsaCrew([string]$suggestedFile='', [string]$suggestedSheet='') {
 $vault = Join-Path $root 'jsa-crews.vault'
 try {
  Initialize-JsaComparison
  $records = Load-Json $vault $null
 } catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'JSA 참여자 조'); return }
 $dialog = New-WorkLookupDialog 'JSA 참여자 조 관리' 548 361
 $groups = New-WorkCombo $dialog 12 10 194 '저장한 참여자 조'
 $name = New-Object Windows.Forms.TextBox
 $name.SetBounds(218,10,203,25)
 $name.AccessibleName = '참여자 조 이름'
 $name.MaxLength = 60
 $dialog.Controls.Add($name)
 $storeCrew = New-Button '조 저장' $dialog 431 9 104 28
 [void](New-WorkStatus $dialog 49 '한 줄에 소속 | 이름 형식으로 입력하세요. 한 조는 최대 6명입니다.')
 $membersBox = New-Object Windows.Forms.TextBox
 $membersBox.Multiline = $true
 $membersBox.ScrollBars = 'Vertical'
 $membersBox.SetBounds(12,79,523,169)
 $membersBox.Anchor = 'Top,Bottom,Left,Right'
 $membersBox.AccessibleName = '참여자 소속과 이름'
 $dialog.Controls.Add($membersBox)
 $status = New-WorkStatus $dialog 258 '참여자와 교육일지 명단을 선택한 시트의 새 사본에 저장합니다.'
 $status.Anchor = 'Bottom,Left,Right'
 $apply = New-Button 'JSA에 넣고 새 사본 저장' $dialog 321 310 215 31 '#D9E7FA'
 $apply.Anchor = 'Bottom,Right'
 $state = @{ Records=$records }
 $refresh = {
  param([string]$selected='')
  $groups.Items.Clear()
  [void]$groups.Items.Add('새 조 입력')
  foreach ($record in $state.Records) { [void]$groups.Items.Add([string]$record.Name) }
  $groups.SelectedIndex = [Math]::Max(0,$groups.Items.IndexOf($selected))
 }
 $groups.Add_SelectedIndexChanged({
  if ($groups.SelectedIndex -lt 0) { return }
  if (!$groups.SelectedIndex) { $name.Clear();$membersBox.Clear();return }
  $record = $state.Records[$groups.SelectedIndex-1]
  $name.Text = $record.Name
  $membersBox.Lines = [string[]]@(foreach ($member in $record.Members) { $member.Team+' | '+$member.Name })
 })
 $storeCrew.Add_Click({
  try {
   $members = @(Read-CrewRows $membersBox.Lines)
   $teamName = $name.Text.Trim()
   if (!$teamName) { throw '저장할 조 이름을 입력하세요.' }
   $next = @($state.Records | Where-Object Name -ne $teamName)
   $next += [pscustomobject]@{ Name=$teamName; Members=$members }
   Save-Json $vault $next
   $state.Records = $next
   & $refresh $teamName
   $status.Text = $members.Count.ToString()+'명의 참여자 조를 저장했습니다.'
  } catch { $status.Text = $_.Exception.GetBaseException().Message }
 })
 $apply.Add_Click({
  try {
   $members = @(Read-CrewRows $membersBox.Lines)
   $source = $suggestedFile
   if (!$source) { $source = Select-WorkWorkbook $dialog '참여자를 넣을 JSA 선택' 'Excel 통합문서 (*.xlsx)|*.xlsx' }
   if (!$source) { return }
   $snapshot = [PmbWorkbookComparison]::ReadValues($source)
   $sheet = Select-JsaSheet $dialog $snapshot $suggestedSheet
   if (!$sheet) { return }
   $picker = New-Object Windows.Forms.SaveFileDialog
   try {
    $picker.Filter = 'Excel 통합문서 (*.xlsx)|*.xlsx'
    $picker.InitialDirectory = [IO.Path]::GetDirectoryName($source)
    $picker.FileName = [IO.Path]::GetFileNameWithoutExtension($source)+'-참여자초안-'+(Get-Date -Format 'HHmmss')+'.xlsx'
    if ($picker.ShowDialog($dialog) -ne 'OK') { return }
    $teams = [string[]]@($members | ForEach-Object Team)
    $names = [string[]]@($members | ForEach-Object Name)
    [PmbWorkbookComparison]::SaveCrewCopy($source,$picker.FileName,$sheet,$teams,$names)
    $status.Text = '초안을 저장했습니다. · '+$sheet+' · '+[IO.Path]::GetFileName($picker.FileName)
   } finally { $picker.Dispose() }
  } catch { $status.Text = $_.Exception.GetBaseException().Message }
 })
 try { & $refresh; [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function New-WorkEntry($owner,[string]$name,[int]$x,[int]$y,[int]$width,[int]$height=24) {
 $entry = New-Object Windows.Forms.TextBox
 $entry.AccessibleName = $name
 $entry.Multiline = $height -gt 28
 $entry.SetBounds($x,$y,$width,$height)
 $owner.Controls.Add($entry)
 return $entry
}

function New-WorkImageFields($owner,[int]$y,$view) {
 $dateCaption = New-Object Windows.Forms.Label
 $dateCaption.Text = '작업일'
 $dateCaption.SetBounds(12,$y+4,47,20)
 $owner.Controls.Add($dateCaption)
 $date = New-Object Windows.Forms.DateTimePicker
 $date.Format = 'Custom'
 $date.CustomFormat = 'yyyy-MM-dd'
 $date.AccessibleName = '파일명에 넣을 작업일'
 $date.SetBounds(64,$y,132,25)
 $owner.Controls.Add($date)
 $permitCaption = New-Object Windows.Forms.Label
 $permitCaption.Text = '허가번호'
 $permitCaption.SetBounds(211,$y+4,59,20)
 $owner.Controls.Add($permitCaption)
 $permit = New-WorkEntry $owner '파일명에 넣을 허가번호' 276 $y ([Math]::Max(64,[Math]::Min(245,$owner.ClientSize.Width-286)))
 $permit.MaxLength = 90
 $comparison = $script:permitJsa
 if ($comparison -and $view -and $comparison.View -eq $view -and $comparison.Url -eq [string]$view.Source) {
  $permit.Text = $comparison.Permit.Text.Trim()
  $actualDate = Convert-PermitDate $comparison.Date.Text
  if ($actualDate) { $date.Value = $actualDate }
 }
 return [pscustomobject]@{Date=$date;Permit=$permit}
}

function Show-WorkPhotoCopy {
 $dialog = New-WorkLookupDialog '작업 사진 이름 지정' 540 216
 [void](New-WorkStatus $dialog 12 '사진을 선택하면 작업일과 허가번호를 붙인 사본을 저장합니다.')
 $fields = New-WorkImageFields $dialog 53 $script:activeWeb
 $status = New-WorkStatus $dialog 94 ''
 $photos = New-Button '사진 선택 및 저장' $dialog 372 159 153 30 '#D9E7FA'
 $photos.Add_Click({
  $source = New-Object Windows.Forms.OpenFileDialog
  $destination = New-Object Windows.Forms.FolderBrowserDialog
  $saved = 0
  try {
   $source.Multiselect = $true
   $source.Filter = '사진 (*.png;*.jpg;*.jpeg;*.webp;*.bmp;*.tif;*.tiff;*.heic)|*.png;*.jpg;*.jpeg;*.webp;*.bmp;*.tif;*.tiff;*.heic'
   if ($source.ShowDialog($dialog) -ne 'OK') { return }
   if ($destination.ShowDialog($dialog) -ne 'OK') { return }
   foreach ($file in $source.FileNames) {
    $name = Get-WorkImageName $fields.Date.Value $fields.Permit.Text ('사진-'+($saved+1).ToString('D2')) ([IO.Path]::GetExtension($file))
    [IO.File]::Copy($file,(Join-Path $destination.SelectedPath $name),$false)
    $saved++
   }
   $status.Text = $saved.ToString()+'개 사진 사본을 저장했습니다.'
  } catch { $status.Text = $saved.ToString()+'개 저장 후 중단 · '+$_.Exception.GetBaseException().Message }
  finally { $destination.Dispose();$source.Dispose() }
 })
 try { [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Convert-PermitDate([string]$value) {
 if ($value.Trim() -match '^(\d{4})(\d{2})(\d{2})$') {
  $value = $Matches[1]+'-'+$Matches[2]+'-'+$Matches[3]
 }
 $parsed = Convert-WorkDate $value
 if ($parsed -and $parsed.Year -ge 2000 -and $parsed.Year -le 2200) { return $parsed }
 return $null
}

function Get-ComparableWorkText([string]$value) {
 return ($value.Normalize([Text.NormalizationForm]::FormKC) -replace '\s+',' ').Trim()
}

function Update-PermitJsaPanel($comparison) {
 $comparison.Grid.Rows.Clear()
 $sheet = [string]$comparison.Sheet.SelectedItem
 $hasJsa = $null -ne $comparison.Snapshot -and [bool]$sheet
 if ($hasJsa -and $comparison.Mode.SelectedIndex -eq 1) {
  $comparison.Grid.Columns[1].HeaderText = '셀'
  $comparison.Grid.Columns[2].HeaderText = '저장된 내용'
  $comparison.Grid.Columns[2].Visible = $true
  $comparison.Grid.Columns[3].Visible = $false
  $fields = @(@('허가번호','H3'),@('작업부서','Z3'),@('작업명','H4'),@('작업일','Z4'),@('장비','H10'),@('노출물질','Z10'))
  foreach ($field in $fields) {
   [void]$comparison.Grid.Rows.Add([object[]]@($field[0],$field[1],(Get-WorkCell $comparison.Snapshot $sheet $field[1]),''))
  }
  foreach ($row in @(7,9)) {
   foreach ($pair in @(@('B','H'),@('N','T'),@('Z','AF'))) {
    $team = Get-WorkCell $comparison.Snapshot $sheet ($pair[0]+$row)
    $name = Get-WorkCell $comparison.Snapshot $sheet ($pair[1]+$row)
    if ((Test-JsaValue $name) -or (Test-JsaValue $team)) {
     [void]$comparison.Grid.Rows.Add([object[]]@('참여자',($pair[1]+$row),(($team+' '+$name).Trim()),''))
    }
   }
  }
  foreach ($row in 12..21) {
   foreach ($field in @(@('작업단계','B'),@('위험요소','H'),@('안전조치','T'))) {
    $cell = $field[1]+$row
    $value = Get-WorkCell $comparison.Snapshot $sheet $cell
    if ($value) { [void]$comparison.Grid.Rows.Add([object[]]@($field[0],$cell,$value,'')) }
   }
  }
  return
 }
 $comparison.Grid.Columns[1].HeaderText = '허가서'
 $comparison.Grid.Columns[2].HeaderText = 'JSA'
 $comparison.Grid.Columns[2].Visible = $hasJsa
 $comparison.Grid.Columns[3].Visible = $hasJsa
 $permit = $comparison.Permit.Text
 $jobName = $comparison.Job.Text
 $date = Convert-PermitDate $comparison.Date.Text
 if (!$hasJsa) {
  $dateText = if ($date) { $date.ToString('yyyy-MM-dd') } else { $comparison.Date.Text }
  foreach ($field in @(@('허가번호',$permit),@('작업명',$jobName),@('작업일',$dateText))) {
   $value = $field[1]
   if (!$value) { $value = '확인 필요' }
   [void]$comparison.Grid.Rows.Add([object[]]@($field[0],$value,'',''))
  }
  return
 }
 $jsaDate = Convert-WorkDate (Get-WorkCell $comparison.Snapshot $sheet 'Z4') $comparison.Snapshot.Date1904
 $fields = @(
  @('허가번호',$permit,(Get-WorkCell $comparison.Snapshot $sheet 'H3')),
  @('작업명',$jobName,(Get-WorkCell $comparison.Snapshot $sheet 'H4')),
  @('작업일',$(if($date){$date.ToString('yyyy-MM-dd')}),$(if($jsaDate){$jsaDate.ToString('yyyy-MM-dd')}))
 )
 foreach ($field in $fields) {
  $a = Get-ComparableWorkText ([string]$field[1])
  $b = Get-ComparableWorkText ([string]$field[2])
  $result = if (!(Test-JsaValue $a) -or !(Test-JsaValue $b)) { '확인 필요' }
            elseif ($a -ieq $b) { '일치' } else { '다름' }
  [void]$comparison.Grid.Rows.Add([object[]]@($field[0],$a,$b,$result))
 }
}

function Read-PermitWebFields($comparison) {
 $view = $script:activeWeb
 if (!$view -or !$view.CoreWebView2) { $comparison.Status.Text = '작업허가서 탭을 먼저 여세요.'; return }
 $source = [string]$view.Source
 $uri = $view.Source
 if (!$uri -or $uri.Scheme -notin @('http','https')) {
  $comparison.Status.Text = '왼쪽 탭에 웹 작업허가서를 먼저 여세요.'
  return
 }
 $context = @{ Origin=$uri.GetLeftPart([UriPartial]::Authority); AllowKzFrames=($uri.Scheme -eq 'https' -and $uri.Host -eq 'she-p.koreazinc.co.kr') } | ConvertTo-Json -Compress
 $readScript = @'
(() => {
 const context=PERMIT_CONTEXT_JSON;
 const controls='input,textarea,[role=textbox],[contenteditable=true],time,[data-value]';
 const labelSelector='label,th,dt,span,strong,b,p,div,td';
 const modal='dialog,[role=dialog],[aria-modal=true],.el-dialog,.ant-modal,.modal.show';
 const normalize=value=>String(value??'').normalize('NFKC').replace(/[\s*＊:：()（）\u200b-\u200f]/g,'').replace(/필수(입력)?$/,'');
 const names = new Map([
  ['허가번호','Permit'],['작업허가번호','Permit'],['허가서번호','Permit'],
  ['작업명내용','Job'],['작업명','Job'],['작업내용','Job'],
  ['작업일자','Date'],['작업일','Date'],['작업예정일','Date']
 ]);
 const keys=['Permit','Job','Date'];
 const visible=node=>!!node && node.getClientRects().length>0 &&
  !node.closest('[hidden],[aria-hidden=true]') && node.ownerDocument.defaultView.getComputedStyle(node).visibility==='visible';
 const isControl=node=>node.matches(controls) &&
  !node.matches('input[type=hidden],input[type=password],input[type=button],input[type=checkbox],input[type=radio],input[type=submit]');
 function valueOf(node,kind,plain=false){
  if(!visible(node) || (!plain && !isControl(node))) return '';
  const text=String(node.value ?? node.getAttribute('datetime') ?? node.getAttribute('data-value') ?? node.innerText ?? '').trim();
  if(!text || text.length>250 || /^(?:선택(?:하세요)?|직접\s*입력|입력하세요|-+)$/.test(text)) return '';
  if(kind==='Permit'){
   const id=text.normalize('NFKC').replace(/[\s\u200b-\u200f]/g,'');
   return /^[A-Z0-9][A-Z0-9()./_-]{3,59}$/i.test(id) && /\d/.test(id) ? id : '';
  }
  if(kind==='Job') return /^[\d\s:/.-]+$/.test(text) ? '' : text.replace(/\s+/g,' ');
  const pieces=text.match(/^(\d{4})(?:(\d{2})(\d{2})|\s*[.\-/년]\s*(\d{1,2})\s*[.\-/월]\s*(\d{1,2}))(?!\d)/);
  if(!pieces) return '';
  const y=+pieces[1],m=+(pieces[2]||pieces[4]),d=+(pieces[3]||pieces[5]);
  const date=new Date(Date.UTC(y,m-1,d));
  return y>=2000 && y<=2200 && date.getUTCMonth()===m-1 && date.getUTCDate()===d ? date.toISOString().slice(0,10) : '';
 }
 function inside(root,node){return node===root || root.contains(node);}
 function linked(label,scope){
  const doc=label.ownerDocument;
  const id=label.getAttribute('for');
  const target=label.control || (id && doc.getElementById(id));
  if(target && inside(scope,target) && isControl(target)) return [target];
  if(!label.id) return [];
  return [...scope.querySelectorAll('[aria-labelledby]')].filter(node=>isControl(node) && node.getAttribute('aria-labelledby').split(/\s+/).includes(label.id));
 }
 function unique(values){
  const distinct=[...new Set(values.filter(Boolean))];
  return distinct.length===1 ? distinct[0] : '';
 }
 function paired(label,kind,scope,labels,allControls){
  const targets=linked(label,scope);
  if(targets.length) return [unique(targets.map(node=>valueOf(node,kind))),5];
  const found=[...label.querySelectorAll(controls)].filter(isControl);
  if(found.length) return [unique(found.map(node=>valueOf(node,kind))),5];
  for(let item=label,depth=0;item && item!==scope && depth<5;item=item.parentElement,depth++){
   const adjacent=item.nextElementSibling;
   if(adjacent){
    if(labels.some(other=>other!==label && inside(adjacent,other))) break;
    const inputs=[adjacent,...adjacent.querySelectorAll(controls)].filter(isControl);
    if(inputs.length) return [unique(inputs.map(node=>valueOf(node,kind))),4];
    if(adjacent.matches('dd,td,[class*=value]')){
     const text=valueOf(adjacent,kind,true);
     if(text && !names.has(normalize(text))) return [text,3];
    }
   }
   const parent=item.parentElement;
   if(!parent || parent===scope || labels.some(other=>other!==label && inside(parent,other)) ||
      [...parent.children].some(child=>!inside(child,label) && (isControl(child) || child.querySelector(controls)))) break;
  }
  // CSS grid and table layouts can put the label and control in different wrappers.
  const box=label.getBoundingClientRect(), y=(box.top+box.bottom)/2;
  const nearest=allControls.map(node=>({node,box:node.getBoundingClientRect()})).filter(item=>{
   const r=item.box;
   if(r.left<box.right-2 || r.left-box.right>760 || y<r.top-7 || y>r.bottom+7) return false;
   return !labels.some(other=>{
    if(other===label || inside(other,label)) return false;
    const b=other.getBoundingClientRect();
    return b.left>=box.right-2 && b.left<r.left-1 && y>=b.top-6 && y<=b.bottom+6;
   });
  }).sort((a,b)=>a.box.left-b.box.left);
  // Only accept the nearest control, including an empty one, to avoid crossing into another field.
  return nearest.length ? [valueOf(nearest[0].node,kind),2] : ['',0];
 }
 function extract(scope,inDialog){
  const labels=[...scope.querySelectorAll(labelSelector)].filter(node=>{
   const raw=node.innerText||'';
   if(!visible(node) || raw.length>42) return false;
   const label=normalize(raw);
   if(!names.has(label)) return false;
   if(node.matches('label,th,dt') && (node.control || node.getAttribute('for'))) return true;
   if(!node.matches('label,th,dt') && node.querySelector(controls)) return false;
   return ![...node.children].some(child=>normalize(child.innerText)===label);
  });
  const allControls=[...scope.querySelectorAll(controls)].filter(node=>isControl(node)&&visible(node));
  const titled=allControls.map(node=>({
   node,kind:names.get(normalize(node.getAttribute('aria-label')||node.getAttribute('placeholder')||node.getAttribute('title')))
  })).filter(item=>item.kind);
  const labelKinds=new Set([...labels.map(node=>names.get(normalize(node.innerText))),...titled.map(item=>item.kind)]);
  if(labelKinds.size<2) return null;
  const result={Rank:(inDialog?100:0),Permit:'',Job:'',Date:''};
  let count=0;
  for(const kind of keys){
   const values=labels.filter(node=>names.get(normalize(node.innerText))===kind)
    .map(node=>paired(node,kind,scope,labels,allControls))
    .concat(titled.filter(item=>item.kind===kind).map(item=>[valueOf(item.node,kind),5]))
    .filter(([value])=>value);
   const best=values.reduce((rank,[,weight])=>Math.max(rank,weight),0);
   const threshold=best>=4 ? 4 : best;
   result[kind]=unique(values.filter(([,weight])=>weight>=threshold).map(([value])=>value));
   if(result[kind]){ count++; result.Rank+=best; }
  }
  result.Rank+=count*20;
  return count ? result : null;
 }
 const results=[];
 const seen=new Set();
 function visit(doc,depth,authorizedParent=false){
  if(!doc || depth>5 || seen.has(doc)) return;
  if(doc.visibilityState==='hidden' || (doc.defaultView?.frameElement && !visible(doc.defaultView.frameElement))) return;
  const origin=doc.location?.origin, host=doc.location?.hostname;
  const approved=origin===context.Origin ||
   (context.AllowKzFrames && doc.location?.protocol==='https:' && host?.endsWith('.koreazinc.co.kr'));
  if(!approved && !(authorizedParent && doc.location?.protocol==='about:')) return;
  seen.add(doc);
  const dialogs=[...doc.querySelectorAll(modal)].filter(visible);
  // An unrelated open dialog must not hide a permit form.
  for(const scope of [...dialogs,doc.body]){
   if(!scope) continue;
   const values=extract(scope,dialogs.includes(scope));
   if(values) results.push(values);
  }
  for(const frame of doc.querySelectorAll('iframe,frame')){
   if(!visible(frame)) continue;
   try { visit(frame.contentDocument,depth+1,true); } catch {}
  }
 }
 visit(document,0);
 return results;
})()
'@
 $readScript = $readScript.Replace('PERMIT_CONTEXT_JSON',$context)
 $tasks = [Collections.Generic.List[object]]::new()
 $tasks.Add($view.CoreWebView2.ExecuteScriptAsync($readScript))
 foreach ($frame in @($view.Tag.PermitFrames.ToArray())) {
  try { if (!$frame.IsDestroyed()) { $tasks.Add($frame.ExecuteScriptAsync($readScript)) } } catch {}
 }
 $clock = [Diagnostics.Stopwatch]::StartNew()
 while (($tasks | Where-Object { !$_.IsCompleted } | Select-Object -First 1) -and $clock.ElapsedMilliseconds -lt 4000) {
  [Windows.Forms.Application]::DoEvents()
  Start-Sleep -Milliseconds 15
 }
 if ($view -ne $script:activeWeb -or $source -ne [string]$view.Source) { throw '페이지가 바뀌었습니다. 현재 허가서 화면에서 다시 읽어 주세요.' }
 $results = @(foreach ($task in $tasks) {
  if (!$task.IsCompleted -or $task.IsFaulted -or $task.IsCanceled) { continue }
  try {
   $decoded = ConvertFrom-Json ($task.GetAwaiter().GetResult())
   foreach ($candidate in @($decoded)) { if ($candidate -and $candidate.Rank) { $candidate } }
  } catch {}
 })
 if (!$results.Count) {
  $comparison.Status.Text = '허가서 항목을 찾지 못했습니다. 허가서 상세를 열고 다시 읽어 주세요.'
  $tooltips.SetToolTip($comparison.Status,$comparison.Status.Text)
  return
 }
 $rank = ($results | Measure-Object -Property Rank -Maximum).Maximum
 $best = @($results | Where-Object Rank -eq $rank)
 $fields = @{}
 foreach ($name in @('Permit','Job','Date')) {
  $values = @($best | ForEach-Object { $_.$name } | Where-Object { $_ } | Select-Object -Unique)
  if ($values.Count -eq 1) { $fields[$name] = [string]$values[0] }
 }
 $comparison.View = $view
 $comparison.Url = $source
 $comparison.Permit.Text = [string]$fields.Permit
 $comparison.Job.Text = [string]$fields.Job
 $date = Convert-PermitDate ([string]$fields.Date)
 $comparison.Date.Text = if ($date) { $date.ToString('yyyy-MM-dd') } else { '' }
 $missing = @(if (!$fields.Permit) {'허가번호'}; if (!$fields.Job) {'작업명'}; if (!$date) {'작업일'})
 $comparison.Status.Text = if (!$missing.Count) { '허가서 읽기 완료 · JSA 파일을 선택하면 대조합니다.' }
                           elseif ($missing.Count -lt 3) { '허가서 일부 읽음 · 확인 필요: '+($missing -join ', ') }
                           else { '허가서 후보가 여러 개입니다. 상세 화면을 하나만 열고 다시 읽어 주세요.' }
 $tooltips.SetToolTip($comparison.Status,$comparison.Status.Text)
 Update-PermitJsaPanel $comparison
}

function Show-PermitJsaPanel {
 if ($script:permitJsa) { $script:permitJsa.Panel.Show();return }
 try { Initialize-JsaComparison }
 catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'허가서·JSA 대조'); return }
 $panel = New-Object Windows.Forms.Panel
 $panel.Dock = 'Right'
 $panel.Width = 402
 $panel.Height = $browserViewport.Height
 $panel.BackColor = '#F3F6FA'
 $panel.AccessibleName = '허가서와 JSA 나란히 보기'
 $headerLabel = New-WorkStatus $panel 12 '허가서 · JSA 대조'
 $headerLabel.Width = $panel.ClientSize.Width-72
 $close = New-Button '×' $panel ($panel.ClientSize.Width-48) 7 36 28 '#D9E7FA' '#24486D'
 $close.Anchor = 'Top,Right'
 $close.Font = $tabCloseFont
 $close.AccessibleName = '허가서 · JSA 대조 패널 닫기'
 $tooltips.SetToolTip($close,$close.AccessibleName)
 $close.BringToFront()
 $read = New-Button '웹 허가서 읽기' $panel 12 44 111 28 '#D9E7FA'
 $pick = New-Button 'JSA 파일 선택' $panel 131 44 108 28
 $crew = New-Button '참여자 조' $panel 247 44 78 28
 $fieldLabels = @(
  (New-WorkStatus $panel 82 '허가번호'),
  (New-WorkStatus $panel 114 '작업명'),
  (New-WorkStatus $panel 167 '작업일')
 )
 foreach ($label in $fieldLabels) {
  $label.Anchor = 'Top,Left'
  $label.Width = 66
 }
 $number = New-WorkEntry $panel '허가서 허가번호' 80 80 311
 $job = New-WorkEntry $panel '허가서 작업명' 80 111 311 46
 $date = New-WorkEntry $panel '허가서 작업일' 80 165 311
 $fileLabel = New-WorkStatus $panel 200 'JSA 파일을 선택하세요.'
 $sheet = New-WorkCombo $panel 12 227 222 '확인할 JSA 시트'
 $mode = New-WorkCombo $panel 241 227 150 'JSA 확인 방식'
 $mode.Items.AddRange([object[]]@('허가서와 대조','JSA 시트 미리보기'))
 $mode.SelectedIndex = 0
 $status = New-WorkStatus $panel 259 '왼쪽에 허가서를 열고 위 버튼으로 값을 읽으세요.'
 $grid = New-WorkLookupGrid $panel 286 ([Math]::Max(80,$panel.Height-299)) @('항목','허가서','JSA','결과')
 $grid.Columns[0].FillWeight = 68
 $grid.Columns[1].FillWeight = 123
 $grid.Columns[2].FillWeight = 123
 $grid.Columns[3].FillWeight = 67
 $grid.DefaultCellStyle.WrapMode = 'True'
 $grid.AutoSizeRowsMode = 'AllCells'
 $comparison = [pscustomobject]@{
  Panel=$panel; Permit=$number; Job=$job; Date=$date; Sheet=$sheet; Status=$status; Mode=$mode
  Grid=$grid; FileLabel=$fileLabel; Snapshot=$null; Path=''; View=$script:activeWeb; Url=[string]$script:activeWeb.Source
 }
 foreach ($control in @($close,$read,$pick,$crew,$number,$job,$date,$sheet,$mode)) { $control.Tag = $comparison }
 $close.Add_Click({param($sender,$e) $sender.Tag.Panel.Hide()})
 $read.Add_Click({
  param($sender,$e)
  $sender.Enabled = $false
  try { Read-PermitWebFields $sender.Tag }
  catch { $sender.Tag.Status.Text = $_.Exception.GetBaseException().Message }
  finally { $sender.Enabled = $true }
 })
 $pick.Add_Click({
  param($sender,$e)
  $current = $sender.Tag
  try {
   $path = Select-WorkWorkbook $form '대조할 JSA 파일' 'Excel 통합문서 (*.xlsx;*.xlsm)|*.xlsx;*.xlsm'
   if (!$path) { return }
   $snapshot = [PmbWorkbookComparison]::ReadValues($path)
   $names = @(Get-JsaSheets $snapshot | Sort-Object)
   if (!$names.Count) { throw '이 파일에서 JSA 시트를 찾을 수 없습니다.' }
   $current.Snapshot=$snapshot
   $current.Path=$path
   $current.FileLabel.Text=[IO.Path]::GetFileName($path)
   $current.Sheet.Items.Clear()
   $current.Sheet.Items.AddRange([object[]]$names)
   if ($names.Count -eq 1) { $current.Sheet.SelectedIndex=0 }
   else { $current.Status.Text='위 목록에서 대조할 JSA 시트를 선택하세요.' }
   Update-PermitJsaPanel $current
  } catch { $current.Status.Text = $_.Exception.GetBaseException().Message }
 })
 $crew.Add_Click({param($sender,$e)
  Show-JsaCrew $sender.Tag.Path ([string]$sender.Tag.Sheet.SelectedItem)
 })
 $sheet.Add_SelectedIndexChanged({ param($sender,$e) Update-PermitJsaPanel $sender.Tag })
 $mode.Add_SelectedIndexChanged({ param($sender,$e) Update-PermitJsaPanel $sender.Tag })
 foreach ($entry in @($number,$job,$date)) {
  $entry.Add_TextChanged({param($sender,$e) Update-PermitJsaPanel $sender.Tag})
 }
 $script:permitJsa = $comparison
 $form.Controls.Add($panel)
 $form.Controls.SetChildIndex($panel,1)
 $form.PerformLayout()
 Update-PermitJsaPanel $comparison
}

function Close-WorkSuggestions($suggestionUi) {
 $suggestionUi.List.Hide()
 $suggestionUi.List.SelectedIndex = -1
}

function Select-WorkSuggestion($suggestionUi,[int]$index) {
 if ($index -lt 0 -or $index -ge $suggestionUi.Choices.Count) { return }
 $choice = $suggestionUi.Choices[$index]
 $suggestionUi.Choosing = $true
 try {
  Close-WorkSuggestions $suggestionUi
  [void]$suggestionUi.Field.Focus()
  $suggestionUi.Field.Text = $choice.Value
  $suggestionUi.Field.SelectionStart = $suggestionUi.Field.TextLength
 } finally { $suggestionUi.Choosing = $false }
 & ($suggestionUi.OnPick) $choice
}

function Show-WorkSuggestions($suggestionUi,$choices) {
 if ($suggestionUi.Choosing) { return }
 $list = $suggestionUi.List
 $field = $suggestionUi.Field
 if (!$field.Focused -or !$field.Text.Trim() -or !$choices.Count) {
  Close-WorkSuggestions $suggestionUi
  return
 }
 $suggestionUi.Choices = @($choices | Select-Object -First 8)
 $list.BeginUpdate()
 try {
  $list.Items.Clear()
  foreach ($choice in $suggestionUi.Choices) { [void]$list.Items.Add($choice.Label) }
 } finally { $list.EndUpdate() }
 $list.SetBounds($field.Left,$field.Bottom+2,$field.Width,($list.ItemHeight*$list.Items.Count+6))
 $list.BringToFront()
 $list.Show()
}

function New-WorkSuggestions($parent,$field,[string]$caption,[scriptblock]$onPick) {
 $list = New-Object Windows.Forms.ListBox
 $list.Visible = $false
 $list.TabStop = $false
 $list.IntegralHeight = $false
 $list.HorizontalScrollbar = $true
 $list.AccessibleName = $caption
 $list.BackColor = '#F7FAFF'
 $list.Anchor = $field.Anchor
 $parent.Controls.Add($list)
 $suggestionUi = [pscustomobject]@{ Field=$field; List=$list; Choices=@(); Choosing=$false; OnPick=$onPick }
 $field.Tag = $suggestionUi
 $list.Tag = $suggestionUi
 $previewKeys = {
  param($sender,$e)
  if (!$sender.Tag.List.Visible) { return }
  if ($e.KeyCode -eq 'Up' -or $e.KeyCode -eq 'Down' -or $e.KeyCode -eq 'Escape' -or
      ($e.KeyCode -eq 'Enter' -and $sender.Tag.List.SelectedIndex -ge 0)) { $e.IsInputKey = $true }
 }
 $field.Add_PreviewKeyDown($previewKeys)
 $list.Add_PreviewKeyDown($previewKeys)
 $handleKeys = {
  param($sender,$e)
  $suggestionUi = $sender.Tag
  if (!$suggestionUi.List.Visible) { return }
  $current = $suggestionUi.List.SelectedIndex
  if ($e.KeyCode -eq 'Down') {
   $suggestionUi.List.SelectedIndex = [Math]::Min($current+1,$suggestionUi.List.Items.Count-1)
  } elseif ($e.KeyCode -eq 'Up') {
   $suggestionUi.List.SelectedIndex = [Math]::Max($current-1,0)
  } elseif ($e.KeyCode -eq 'Escape') {
   Close-WorkSuggestions $suggestionUi
   [void]$suggestionUi.Field.Focus()
  } elseif ($e.KeyCode -eq 'Enter' -and $current -ge 0) {
   Select-WorkSuggestion $suggestionUi $current
  } else { return }
  $e.SuppressKeyPress = $true
 }
 $field.Add_KeyDown($handleKeys)
 $list.Add_KeyDown($handleKeys)
 $leave = {
  param($sender,$e)
  if (!$sender.IsHandleCreated -or $sender.IsDisposed) { return }
  [void]$sender.BeginInvoke([Action[object]]{
   param($suggestionUi)
   if (!$suggestionUi.Field.IsDisposed -and !$suggestionUi.Field.Focused -and !$suggestionUi.List.Focused) {
    Close-WorkSuggestions $suggestionUi
   }
  },[object[]]@($sender.Tag))
 }
 $field.Add_Leave($leave)
 $list.Add_Leave($leave)
 $list.Add_MouseUp({
  param($sender,$e)
  if ($e.Button -eq 'Left') { Select-WorkSuggestion $sender.Tag ($sender.IndexFromPoint($e.Location)) }
 })
 return $suggestionUi
}

function Get-WorkCell($snapshot,[string]$sheet,[string]$cell) {
 $value = $null
 if ($snapshot.Cells.TryGetValue(($sheet+[char]31+$cell),[ref]$value)) { return $value.Trim() }
 return ''
}

function Get-JsaSheets($snapshot) {
 $suffix = [string][char]31+'T4'
 foreach ($key in $snapshot.Cells.Keys) {
  if (!$key.EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)) { continue }
  $sheet = $key.Substring(0,$key.Length-$suffix.Length)
  if (($snapshot.Cells[$key] -replace '\s+','') -eq 'D-JSA일자' -and
      ((Get-WorkCell $snapshot $sheet 'B3') -replace '\s+','') -eq '허가번호') { $sheet }
 }
}

function Convert-WorkDate([string]$value,[bool]$date1904 = $false) {
 $value = $value.Trim()
 $culture = [Globalization.CultureInfo]::InvariantCulture
 if ($value -match '^(?<y>\d{4})\s*[.년/-]\s*(?<m>\d{1,2})\s*[.월/-]\s*(?<d>\d{1,2})(?!\d)') {
  try { return [datetime]::new([int]$Matches.y,[int]$Matches.m,[int]$Matches.d) } catch { return $null }
 }
 $number = 0.0
 if ($value -match '^\d+(?:\.\d+)?$' -and
     [double]::TryParse($value,[Globalization.NumberStyles]::AllowDecimalPoint,$culture,[ref]$number) -and
     $number -gt 0 -and $number -lt 100000) {
  if ($date1904) { $number += 1462 }
  return [datetime]::FromOADate($number).Date
 }
 return $null
}

function Test-JsaValue([string]$value) {
 return ($value.Trim() -notin @('','-','–','—','0','해당 없음','해당없음','없음','미정','미입력','선택하세요'))
}

function Get-JsaMissingFields($snapshot,[string]$sheet) {
 foreach ($field in @(@('허가번호','H3'),@('작업부서(업체명)','Z3'),@('작업 내용','H4'),@('D-JSA 일자','Z4'))) {
  $value = Get-WorkCell $snapshot $sheet $field[1]
  if (!(Test-JsaValue $value)) {
   [pscustomobject]@{Field=$field[0];Cell=$field[1];Issue='값을 입력해 주세요.'}
  } elseif ($field[1] -eq 'Z4' -and !(Convert-WorkDate $value $snapshot.Date1904)) {
   [pscustomobject]@{Field=$field[0];Cell=$field[1];Issue='작업일자를 확인해 주세요.'}
  }
 }
 $complete = 0
 $named = 0
 foreach ($line in @(7,9)) {
  foreach ($pair in @(@('B','H'),@('N','T'),@('Z','AF'))) {
   $teamCell = $pair[0]+$line
   $nameCell = $pair[1]+$line
   $team = Test-JsaValue (Get-WorkCell $snapshot $sheet $teamCell)
   $name = Test-JsaValue (Get-WorkCell $snapshot $sheet $nameCell)
   if ($name) { $named++ }
   if ($team -and $name) { $complete++; continue }
   if ($name) { [pscustomobject]@{Field='참여자 소속';Cell=$teamCell;Issue='이름에 대응하는 소속을 입력해 주세요.'} }
   if ($team) { [pscustomobject]@{Field='참여자 이름';Cell=$nameCell;Issue='소속에 대응하는 이름을 입력해 주세요.'} }
  }
 }
 if (!$complete -and !$named) {
  [pscustomobject]@{Field='D-JSA 참여자';Cell='B7:AK9';Issue='참여자 이름과 소속을 확인해 주세요.'}
 }
}

function Show-JsaBlankCheck {
 try { Initialize-JsaComparison }
 catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'JSA 빈칸 검사'); return }
 $dialog = New-WorkLookupDialog 'JSA 빈칸 검사' 710 345
 $pick = New-Button 'JSA 파일 선택' $dialog 12 10 118 28 '#D9E7FA'
 $selection = New-Object Windows.Forms.ComboBox
 $selection.DropDownStyle = 'DropDownList'
 $selection.AccessibleName = '검사할 JSA 시트'
 $selection.SetBounds(140,12,190,25)
 $dialog.Controls.Add($selection)
 $open = New-Button '선택한 파일 열기' $dialog 343 10 132 28
 $open.Enabled = $false
 $fileLabel = New-WorkStatus $dialog 44 'JSA 파일을 선택하세요.'
 $grid = New-WorkLookupGrid $dialog 73 225 @('항목','셀','확인할 내용')
 $grid.Columns[1].FillWeight = 45
 $grid.Columns[2].FillWeight = 160
 $status = New-WorkStatus $dialog 309 '저장된 값으로 검사합니다. Excel에서 저장한 뒤 다시 검사할 수 있습니다.'
 $status.Anchor = 'Bottom,Left,Right'
 $state = @{ Snapshot=$null; Path='' }
 $refresh = New-Button '다시 검사' $dialog 484 10 87 28
 $refresh.Enabled = $false
 $showSelected = {
  $grid.Rows.Clear()
  if (!$state.Snapshot -or $null -eq $selection.SelectedItem) { return }
  $issues = @(Get-JsaMissingFields $state.Snapshot ([string]$selection.SelectedItem))
  foreach ($issue in $issues) { [void]$grid.Rows.Add([object[]]@($issue.Field,$issue.Cell,$issue.Issue)) }
  $status.Text = if ($issues.Count) { '확인할 항목 '+$issues.Count+'개 · 저장된 파일 기준' }
                 else { '선택한 시트에서 확인 대상 빈칸 0개 · 저장된 파일 기준' }
 }
 $loadFile = {
  param([string]$path,[string]$preferredSheet)
  $state.Snapshot = $null
  $state.Path = $path
  $open.Enabled = $true
  $refresh.Enabled = $true
  $selection.Items.Clear()
  $grid.Rows.Clear()
  $fileLabel.Text = $path
  try {
   $state.Snapshot = [PmbWorkbookComparison]::ReadValues($path)
   $sheets = @(Get-JsaSheets $state.Snapshot | Sort-Object)
   foreach ($sheet in $sheets) { [void]$selection.Items.Add($sheet) }
   if (!$sheets.Count) { $status.Text = '이 파일에서 지원하는 JSA 시트를 찾지 못했습니다.' }
   elseif ($preferredSheet -and $selection.Items.Contains($preferredSheet)) { $selection.SelectedItem = $preferredSheet }
   elseif ($sheets.Count -eq 1) { $selection.SelectedIndex = 0 }
   else { $status.Text = '위 목록에서 검사할 JSA 시트를 선택하세요.' }
  } catch { $status.Text = '파일을 검사할 수 없습니다. '+$_.Exception.GetBaseException().Message }
 }
 $selection.Add_SelectedIndexChanged($showSelected)
 $pick.Add_Click({
  $picker = New-Object Windows.Forms.OpenFileDialog
  try {
   $picker.Filter = 'Excel 통합문서 (*.xlsx;*.xlsm)|*.xlsx;*.xlsm'
   $directory = Get-WorkFormDirectory ($workForms | Where-Object Key -eq 'jsa')
   if ([IO.Directory]::Exists($directory)) { $picker.InitialDirectory = $directory }
   if ($picker.ShowDialog($dialog) -eq 'OK') { & $loadFile $picker.FileName '' }
  } finally { $picker.Dispose() }
 })
 $refresh.Add_Click({ & $loadFile $state.Path ([string]$selection.SelectedItem) })
 $open.Add_Click({
  try { Start-Process -FilePath $state.Path -ErrorAction Stop }
  catch { $status.Text = $_.Exception.Message }
 })
 try { [void]$dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Get-WorkDocumentEntries($snapshot) {
 foreach ($sheet in (Get-JsaSheets $snapshot | Sort-Object)) {
  [pscustomobject]@{
   Kind='JSA'; Sheet=$sheet
   Date=(Convert-WorkDate (Get-WorkCell $snapshot $sheet 'Z4') $snapshot.Date1904)
   Title=(Get-WorkCell $snapshot $sheet 'H4')
   Detail=(Get-WorkCell $snapshot $sheet 'Z3')
  }
 }
 $suffix = [string][char]31+'A1'
 foreach ($key in $snapshot.Cells.Keys) {
  if (!$key.EndsWith($suffix,[StringComparison]::OrdinalIgnoreCase)) { continue }
  $header = $snapshot.Cells[$key] -replace '\s+',''
  $kind = switch ($header) { '공사일보' { '공사' } '단가작업일보' { '단가' } '단가일보' { '단가' } }
  if (!$kind) { continue }
  $sheet = $key.Substring(0,$key.Length-$suffix.Length)
  $tasks = @(foreach ($row in (7..14)) {
   $task = Get-WorkCell $snapshot $sheet ('B'+$row)
   if ($task) { $task }
  })
  [pscustomobject]@{
   Kind=$kind; Sheet=$sheet
   Date=(Convert-WorkDate (Get-WorkCell $snapshot $sheet 'A4') $snapshot.Date1904)
   Title=((Get-WorkCell $snapshot $sheet 'A5') -replace '^\s*공사명\s*[:：]\s*','')
   Detail=($tasks -join ' · ')
  }
 }
}

function Read-WorkDocument($candidate) {
 $file = $candidate.File
 $problem = $false
 try {
  $snapshot = [PmbWorkbookComparison]::ReadValues($file.FullName)
  $entries = @(Get-WorkDocumentEntries $snapshot)
 } catch {
  $entries = @()
  $problem = $true
 }
 if (!$entries.Count) {
  $kind = $candidate.Kind
  if (!$kind) {
   $known = $workForms | Where-Object { $file.BaseName -like ('*'+$_.Title+'*') } | Select-Object -First 1
   if ($known) { $kind = $known.Label }
  }
  if ($kind) { $entries = @([pscustomobject]@{Kind=$kind;Sheet='';Date=$null;Title='';Detail=''}) }
 }
 foreach ($entry in $entries) {
  $source = '작업일'
  if (!$entry.Date -and $file.BaseName -match '(?<!\d)(\d{4}[-.]\d{1,2}[-.]\d{1,2})(?!\d)') {
   $entry.Date = Convert-WorkDate $Matches[1]
   if ($entry.Date) { $source = '파일명' }
  }
  if (!$entry.Date) { $entry.Date = $file.LastWriteTime.Date; $source = '수정일' }
  $entry | Add-Member -NotePropertyName DateSource -NotePropertyValue $source
 }
 return [pscustomobject]@{File=$file;Entries=$entries;ReadError=$problem}
}

function Get-DocumentSuggestions($documents,[string]$query,[string]$kind,$startDate,$endDate) {
 $text = ($query -replace '\s+',' ').Trim()
 if (!$text) { return }
 $options = @(foreach ($document in $documents) {
  foreach ($entry in $document.Entries) {
   if (($kind -ne '전체' -and $kind -ne $entry.Kind) -or
       ($null -ne $startDate -and $entry.Date -lt $startDate) -or
       ($null -ne $endDate -and $entry.Date -gt $endDate)) { continue }
   $labels = @($entry.Title)
   if ($entry.Kind -ne 'JSA') { $labels += @($entry.Detail -split ' · ' -replace '^\s*\d+\s*[.)]\s*','') }
   if (!$entry.Title) { $labels += $document.File.BaseName }
   foreach ($label in $labels) {
    $value = ([string]$label -replace '\s+',' ').Trim()
    if (!$value -or $value.IndexOf($text,[StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
    [pscustomobject]@{
     Label=$entry.Kind+' · '+$value; Value=$value; Date=$entry.Date
     Prefix=$value.StartsWith($text,[StringComparison]::OrdinalIgnoreCase)
    }
   }
  }
 })
 $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 $count = 0
 foreach ($option in ($options | Sort-Object @{Expression='Prefix';Descending=$true},@{Expression='Date';Descending=$true},Value)) {
  if (!$seen.Add($option.Value)) { continue }
  $option
  $count++
  if ($count -eq 8) { break }
 }
}

function Show-WorkDocumentSearch {
 try { Initialize-JsaComparison }
 catch { [void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'문서 검색'); return }
 $dialog = New-WorkLookupDialog '날짜별 문서 검색' 770 431
 $query = New-Object Windows.Forms.TextBox
 $query.SetBounds(12,12,294,24)
 $query.AccessibleName = '작업명, 부서 또는 파일명 찾기'
 $dialog.Controls.Add($query)
 $type = New-Object Windows.Forms.ComboBox
 $type.DropDownStyle = 'DropDownList'
 $type.AccessibleName = '문서 종류'
 $type.SetBounds(314,12,98,24)
 $type.Items.AddRange([object[]]@('전체','JSA','공사','단가','장비사용계획서'))
 $type.SelectedIndex = 0
 $dialog.Controls.Add($type)
 $find = New-Button '검색' $dialog 420 10 68 26 '#D9E7FA'
 $dialog.AcceptButton = $find
 $choose = New-Button '폴더 추가' $dialog 498 10 86 26
 $reload = New-Button '새로 고침' $dialog 592 10 86 26
 $fromLabel = New-WorkStatus $dialog 47 '시작일'
 $fromLabel.Width = 51
 $fromLabel.Anchor = 'Top,Left'
 $untilLabel = New-WorkStatus $dialog 47 '종료일'
 $untilLabel.SetBounds(220,47,51,22)
 $untilLabel.Anchor = 'Top,Left'
 $from = New-Object Windows.Forms.DateTimePicker
 $until = New-Object Windows.Forms.DateTimePicker
 $from.SetBounds(65,43,145,24)
 $until.SetBounds(272,43,145,24)
 $from.AccessibleName = '시작일'
 $until.AccessibleName = '종료일'
 foreach ($datePicker in @($from,$until)) {
  $datePicker.Format = 'Custom'
  $datePicker.CustomFormat = 'yyyy-MM-dd'
  $datePicker.ShowCheckBox = $true
  $datePicker.Checked = $false
  $dialog.Controls.Add($datePicker)
 }
 $status = New-WorkStatus $dialog 78 '입력하면 작업명 후보가 표시됩니다. 날짜는 체크한 경우에만 적용합니다.'
 $grid = New-WorkLookupGrid $dialog 103 278 @('날짜','기준','구분','작업명 / 일보 제목','파일')
 $grid.Columns[0].FillWeight = 70
 $grid.Columns[1].FillWeight = 43
 $grid.Columns[2].FillWeight = 43
 $grid.Columns[3].FillWeight = 160
 $grid.Columns[4].FillWeight = 158
 $open = New-Button '엑셀 열기' $dialog 12 392 96 27 '#D9E7FA'
 $folderButton = New-Button '저장 폴더 열기' $dialog 118 392 118 27
 foreach ($button in @($open,$folderButton)) { $button.Anchor='Bottom,Left'; $button.Enabled=$false }
 $state = @{
  Extra=''; Queue=[Collections.Generic.Queue[object]]::new()
  Documents=[Collections.Generic.List[object]]::new(); Failed=0; Total=0
 }
 $timer = New-Object Windows.Forms.Timer
 $timer.Interval = 25
 $applyFilters = {
  $grid.Rows.Clear()
  if ($from.Checked -and $until.Checked -and $from.Value.Date -gt $until.Value.Date) {
   $status.Text = '시작일을 종료일보다 앞서거나 같은 날짜로 지정하세요.'
   return
  }
  $terms = @($query.Text.Trim() -split '\s+' | Where-Object { $_ })
  $matches = @(foreach ($document in $state.Documents) {
   foreach ($entry in $document.Entries) {
    if ($type.SelectedIndex -gt 0 -and $entry.Kind -ne $type.SelectedItem) { continue }
    if ($from.Checked -and $entry.Date -lt $from.Value.Date) { continue }
    if ($until.Checked -and $entry.Date -gt $until.Value.Date) { continue }
    $searchText = $entry.Title+' '+$entry.Detail+' '+$entry.Sheet+' '+$document.File.Name
    $matched = $true
    foreach ($term in $terms) {
     if ($searchText.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0) { $matched = $false; break }
    }
    if ($matched) { [pscustomobject]@{Entry=$entry;File=$document.File} }
   }
  })
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($match in ($matches | Sort-Object @{Expression={$_.Entry.Date};Descending=$true},@{Expression={$_.File.LastWriteTimeUtc};Descending=$true})) {
   if (!$seen.Add($match.File.FullName)) { continue }
   $entry = $match.Entry
   $title = if ($entry.Title) { $entry.Title } else { $match.File.BaseName }
   $row = $grid.Rows.Add([object[]]@($entry.Date.ToString('yyyy-MM-dd'),$entry.DateSource,$entry.Kind,$title,$match.File.Name))
   $grid.Rows[$row].Tag = $match.File.FullName
   $grid.Rows[$row].Cells[3].ToolTipText = ($title+' '+$entry.Detail).Trim()
   $grid.Rows[$row].Cells[4].ToolTipText = $match.File.FullName
  }
  $status.Text = '검색 결과 '+$grid.Rows.Count+'개 · 업무 문서 폴더' + $(if ($state.Extra) { '와 추가 폴더' })
  if ($state.Failed) { $status.Text += ' · 읽지 못한 파일 또는 폴더 '+$state.Failed+'개' }
 }
 $docSuggestions = New-WorkSuggestions $dialog $query '작업명 추천' { & $applyFilters }
 $updateSuggestions = {
  if ($docSuggestions.Choosing) { return }
  if (!$query.Focused -or !$query.Text.Trim() -or $timer.Enabled) {
   Close-WorkSuggestions $docSuggestions
   return
  }
  $startDate = if ($from.Checked) { $from.Value.Date }
  $endDate = if ($until.Checked) { $until.Value.Date }
  $choices = @(Get-DocumentSuggestions $state.Documents $query.Text ([string]$type.SelectedItem) $startDate $endDate)
  Show-WorkSuggestions $docSuggestions $choices
 }
 $query.Add_TextChanged({ & $updateSuggestions })
 $startScan = {
  $timer.Stop()
  Close-WorkSuggestions $docSuggestions
  $state.Queue.Clear()
  $state.Documents.Clear()
  $grid.Rows.Clear()
  $state.Failed = 0
  $locations = @($workForms | ForEach-Object { @{Path=(Get-WorkFormDirectory $_);Kind=$_.Label} })
  if ($state.Extra) { $locations += @{Path=$state.Extra;Kind=''} }
  $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($location in $locations) {
   if (![IO.Directory]::Exists($location.Path)) { continue }
   try {
    foreach ($file in (Get-ChildItem -LiteralPath $location.Path -File -ErrorAction Stop)) {
     if ($file.Name.StartsWith('~$') -or $file.Name.StartsWith('.pmb-') -or $file.Extension -notin @('.xlsx','.xlsm')) { continue }
     if ($paths.Add($file.FullName)) { $state.Queue.Enqueue(@{File=$file;Kind=$location.Kind}) }
    }
   } catch { $state.Failed++ }
  }
  $state.Total = $state.Queue.Count
  $find.Enabled = !$state.Total
  if ($state.Total) { $status.Text = '저장된 엑셀 문서를 읽고 있습니다.'; $timer.Start() }
  else { & $applyFilters }
 }
 $timer.Add_Tick({
  for ($i=0; $i -lt 3 -and $state.Queue.Count; $i++) {
   $candidate = $state.Queue.Dequeue()
   try {
    $document = Read-WorkDocument $candidate
    if ($document.ReadError) { $state.Failed++ }
    if ($document.Entries.Count) { $state.Documents.Add($document) }
   } catch { $state.Failed++ }
  }
  if ($state.Queue.Count) {
   $status.Text = '저장된 파일 읽기 '+($state.Total-$state.Queue.Count)+' / '+$state.Total
  } else {
   $timer.Stop()
   $find.Enabled = $true
   & $applyFilters
   & $updateSuggestions
  }
 })
 $grid.Add_SelectionChanged({
  $open.Enabled = $null -ne $grid.CurrentRow
  $folderButton.Enabled = $open.Enabled
 })
 $openSelected = {
  if (!$grid.CurrentRow) { return }
  try { Start-Process -FilePath $grid.CurrentRow.Tag -ErrorAction Stop }
  catch { $status.Text = $_.Exception.Message }
 }
 $open.Add_Click($openSelected)
 $grid.Add_CellDoubleClick({ param($sender,$e) if ($e.RowIndex -ge 0) { & $openSelected } })
 $folderButton.Add_Click({
  if (!$grid.CurrentRow) { return }
  try { Start-Process -FilePath ([IO.Path]::GetDirectoryName($grid.CurrentRow.Tag)) -ErrorAction Stop }
  catch { $status.Text = $_.Exception.Message }
 })
 $find.Add_Click({ Close-WorkSuggestions $docSuggestions; & $applyFilters })
 $reload.Add_Click({ & $startScan })
 $choose.Add_Click({
  $picker = New-Object Windows.Forms.FolderBrowserDialog
  try {
   $picker.Description = '검색할 엑셀 파일이 들어 있는 폴더를 선택하세요.'
   if ($state.Extra) { $picker.SelectedPath = $state.Extra }
   if ($picker.ShowDialog($dialog) -eq 'OK') { $state.Extra = $picker.SelectedPath; & $startScan }
  } finally { $picker.Dispose() }
 })
 $dialog.Add_Shown({ & $startScan })
 try { [void]$dialog.ShowDialog($form) } finally { $timer.Stop(); $timer.Dispose(); $dialog.Dispose() }
}

function Get-DepartmentSearchKey([string]$text) {
 return ($text.Normalize([Text.NormalizationForm]::FormKC).ToUpperInvariant() -replace '[\s·._-]','')
}

function Get-DepartmentContactKey($contact) {
 $department = Get-DepartmentSearchKey $contact.Department
 if ($department) { return 'department:'+$department }
 return 'person:'+(Get-DepartmentSearchKey $contact.Name)
}

function Read-DepartmentRoster([string]$path) {
 if ((Get-Item -LiteralPath $path).Length -gt 2097152) { throw '명단 파일은 2MB 이하로 저장해 주세요.' }
 $rows = @(Import-Csv -LiteralPath $path -Encoding UTF8 -ErrorAction Stop)
 if (!$rows.Count -or !$rows[0].PSObject.Properties['부서'] -or !$rows[0].PSObject.Properties['담당자']) {
  throw '첫 줄에 부서, 담당자 열이 있는 CSV 파일을 선택하세요. 전화번호, 직책, 별칭은 선택 항목입니다.'
 }
 $rows
}

function Get-DepartmentRosterRevision($rows) {
 if (!$rows[0].PSObject.Properties['명단버전']) { return 0 }
 $revisions = @($rows.'명단버전' | Select-Object -Unique)
 $date = [datetime]::MinValue
 if ($revisions.Count -ne 1 -or ![datetime]::TryParseExact($revisions[0], 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date)) {
  throw '명단버전 열에 같은 날짜를 YYYYMMDD 형식으로 입력하세요.'
 }
 return [int]$revisions[0]
}

function Get-DepartmentRosterScope($rows,[int]$revision) {
 if (!$rows[0].PSObject.Properties['교체범위']) { return '' }
 $scopes = @($rows.'교체범위' | Select-Object -Unique)
 if ($scopes.Count -ne 1 -or !$revision -or [string]::IsNullOrWhiteSpace($scopes[0])) {
  throw '교체할 명단에는 같은 교체범위와 명단버전을 입력하세요.'
 }
 return ([string]$scopes[0]).Trim()
}

function Find-DownloadedDepartmentRoster {
 foreach ($directory in (Get-PersonalDownloadDirectories)) {
  Get-ChildItem -LiteralPath $directory -Filter '토건_부서_담당자*.csv' -File -ErrorAction SilentlyContinue |
   Where-Object { $_.Name -match '^토건_부서_담당자(?: ?\(\d+\))?\.csv$' }
 }
}

function Merge-DepartmentRoster($existing,$rows,[switch]$FillMissingPhones,[string]$scope) {
 $entries = [ordered]@{}
 $savedPhones = @{}
 $existingNames = @{}
 $scopeKey = Get-DepartmentSearchKey $scope
 $incomingNames = @{}
 if ($scopeKey) {
  foreach ($row in $rows) { $incomingNames[(Get-DepartmentSearchKey $row.담당자)] = $true }
 }
 foreach ($contact in $existing) {
  $name = Get-DepartmentSearchKey $contact.Name
  $existingNames[$name] = $true
  if ($contact.Phone) {
   if (!$savedPhones.ContainsKey($name)) { $savedPhones[$name] = $contact.Phone }
   elseif ($savedPhones[$name] -ne $contact.Phone) { $savedPhones[$name] = '' }
  }
  if ($scopeKey) {
   $aliases = @($contact.Aliases -split '\|' | ForEach-Object { Get-DepartmentSearchKey $_ })
   if ($scopeKey -in $aliases) {
    if (!$incomingNames.ContainsKey($name) -and $contact.Phone) {
     $entry = [pscustomobject]@{Department=''; Name=$contact.Name; Role=$contact.Role; Aliases=$scope; Phone=$contact.Phone}
     $entries[(Get-DepartmentContactKey $entry)] = $entry
    }
    continue
   }
   if ($incomingNames.ContainsKey($name) -and (!$contact.Department -or !$contact.Aliases)) { continue }
  }
  $entries[(Get-DepartmentContactKey $contact)] = $contact
 }
 $newPhones = @{}
 $count = 0
 foreach ($row in $rows) {
  $department = ([string]$row.부서).Trim()
  $person = ([string]$row.담당자).Trim()
  $phone = ([string]$row.전화번호).Trim()
  if (!$department -and !$person -and !$phone) { continue }
  if (!$person -or (!$department -and !$phone)) {
   throw '담당자와 부서 또는 전화번호를 함께 입력해 주세요.'
  }
  $name = Get-DepartmentSearchKey $person
  if ($phone) {
   if ($newPhones.ContainsKey($name) -and $newPhones[$name] -ne $phone) {
    throw "한 담당자에게 서로 다른 전화번호가 입력되어 있습니다. ($person)"
   }
   $newPhones[$name] = $phone
  }
  $entry = [pscustomobject]@{
   Department=$department; Name=$person; Role=([string]$row.직책).Trim()
   Aliases=([string]$row.별칭).Trim(); Phone=$phone
  }
  $key = Get-DepartmentContactKey $entry
  if (!$entry.Phone -and $savedPhones.ContainsKey($name)) { $entry.Phone = $savedPhones[$name] }
  # Legacy downloads can fill in contact details without replacing saved assignments.
  if (!$FillMissingPhones -or !$existing.Count -or (!$department -and !$existingNames.ContainsKey($name))) {
   $entries[$key] = $entry
  }
  $count++
 }
 if (!$count) { throw '가져올 담당자가 없습니다.' }
 foreach ($entry in $entries.Values) {
  $name = Get-DepartmentSearchKey $entry.Name
  if (!$newPhones.ContainsKey($name) -or ($FillMissingPhones -and $savedPhones.ContainsKey($name))) { $entry; continue }
  [pscustomobject]@{
   Department=$entry.Department; Name=$entry.Name; Role=$entry.Role
   Aliases=$entry.Aliases; Phone=$newPhones[$name]
  }
 }
}

function ConvertTo-PlantRoster($contacts) {
 $byDepartment = @{}
 $phoneBook = [ordered]@{}
 $phonesByName = @{}
 foreach ($contact in $contacts) {
  $name = Get-DepartmentSearchKey $contact.Name
  if (!$name) { continue }
  $department = Get-DepartmentSearchKey $contact.Department
  if ($department) { $byDepartment[$department] = $contact }
  $phone = Get-DepartmentSearchKey $contact.Phone
  if ($phone) {
   if (!$phonesByName.ContainsKey($name)) { $phonesByName[$name] = $contact.Phone }
   elseif ((Get-DepartmentSearchKey $phonesByName[$name]) -ne $phone) { $phonesByName[$name] = '' }
  }
  $phoneBook[$name+'|'+$phone] = [pscustomobject]@{
   Department=''; Name=$contact.Name; Role=$contact.Role; Aliases=''; Phone=$contact.Phone
  }
 }

 # Recover the two current assignments from the confirmed entries in older rosters.
 $combined = @('2·3공장','2,3공장')
 $combinedKeys = @($combined | ForEach-Object { Get-DepartmentSearchKey $_ })
 $hasCombined = @($combinedKeys | Where-Object { $byDepartment.ContainsKey($_) }).Count -gt 0
 $firstPlantSources = if ($hasCombined) { @('1공장') } else { @('동제련2팀','1공장 연단지','연단지','1공장') }
 $groups = @(
  @{Department='1공장'; Aliases=''; Sources=@($firstPlantSources)}
  @{Department='2·3공장'; Aliases='2공장|3공장|2,3공장'; Sources=($combined + @('귀금속','기술연구소','3공장'))}
 )
 foreach ($group in $groups) {
  foreach ($source in $group.Sources) {
   $contact = $byDepartment[(Get-DepartmentSearchKey $source)]
   if (!$contact) { continue }
   $name = Get-DepartmentSearchKey $contact.Name
   $phone = if ($contact.Phone) { $contact.Phone } else { $phonesByName[$name] }
   $phoneBook.Remove($name+'|'+(Get-DepartmentSearchKey $phone))
   [pscustomobject]@{Department=$group.Department; Name=$contact.Name; Role=$contact.Role; Aliases=$group.Aliases; Phone=$phone}
   break
  }
 }
 foreach ($person in $phoneBook.Values) {
  if (!$person.Phone -and $phonesByName.ContainsKey((Get-DepartmentSearchKey $person.Name))) { continue }
  $person
 }
}

function Save-DepartmentRoster([string]$contactFile,$state,$contacts,[int]$revision,[string]$scope) {
 $plantRoster = @(ConvertTo-PlantRoster $contacts)
 Save-Json $contactFile ([pscustomobject]@{Contacts=$plantRoster; RosterRevision=$revision; RosterScope=$scope; PlantRoster=$true})
 $state.Contacts = $plantRoster
 $state.RosterRevision = $revision
 $state.RosterScope = $scope
 $state.PlantRoster = $true
}

function Update-DownloadedDepartmentRoster([string]$contactFile,$state) {
 $latestRows = $null
 $latestRevision = $state.RosterRevision
 $latestScope = $state.RosterScope
 $legacyRows = $null
 $namesWithPhones = @{}
 foreach ($contact in $state.Contacts) {
  if ($contact.Phone) { $namesWithPhones[(Get-DepartmentSearchKey $contact.Name)] = $true }
 }
 foreach ($file in (Find-DownloadedDepartmentRoster | Sort-Object LastWriteTimeUtc -Descending)) {
  try {
   $rows = @(Read-DepartmentRoster $file.FullName)
   $revision = Get-DepartmentRosterRevision $rows
   $scope = Get-DepartmentRosterScope $rows $revision
  }
  catch { continue }
  if ($revision -gt $latestRevision -or ($revision -eq $latestRevision -and $scope -and !$latestScope)) {
   $latestRows = $rows
   $latestRevision = $revision
   $latestScope = $scope
  } elseif (!$revision -and !$state.RosterRevision -and !$legacyRows) {
   if (!$state.Contacts.Count) { $legacyRows = $rows; continue }
   $legacyRows = @(foreach ($row in $rows) {
    if ($row.담당자 -and $row.전화번호 -and !$namesWithPhones.ContainsKey((Get-DepartmentSearchKey $row.담당자))) {
     [pscustomobject]@{부서=''; 담당자=$row.담당자; 직책=$row.직책; 별칭=$row.별칭; 전화번호=$row.전화번호}
    }
   })
  }
 }
 if ($latestRows) {
  $updated = @(Merge-DepartmentRoster $state.Contacts $latestRows -Scope $latestScope)
 } elseif ($legacyRows) {
  $updated = @(Merge-DepartmentRoster $state.Contacts $legacyRows -FillMissingPhones)
 } else { return }
 Save-DepartmentRoster $contactFile $state $updated $latestRevision $latestScope
}

function Initialize-DepartmentRoster([string]$contactFile,$state) {
 $savedContacts = Load-Json $contactFile $null
 if ($savedContacts.Count -eq 1 -and $savedContacts[0].PSObject.Properties['RosterRevision']) {
  $state.Contacts = @($savedContacts[0].Contacts)
  $state.RosterRevision = [int]$savedContacts[0].RosterRevision
  $state.RosterScope = [string]$savedContacts[0].RosterScope
  $state.PlantRoster = [bool]$savedContacts[0].PlantRoster
 } else { $state.Contacts = $savedContacts }
 $downloadIssue = ''
 try {
  Update-DownloadedDepartmentRoster $contactFile $state
 } catch { $downloadIssue = '다운로드 명단을 적용할 수 없습니다. '+$_.Exception.GetBaseException().Message }
 if (!$state.PlantRoster -and $state.Contacts.Count) {
  try { Save-DepartmentRoster $contactFile $state $state.Contacts $state.RosterRevision $state.RosterScope }
  catch {
   $state.Contacts = @(ConvertTo-PlantRoster $state.Contacts)
   $downloadIssue = '정리한 명단을 저장할 수 없습니다. '+$_.Exception.GetBaseException().Message
  }
 }
 return $downloadIssue
}

function Show-DepartmentLookup([switch]$PhoneBook) {
 $contactFile = Join-Path $root 'department-contacts.vault'
 $title = if ($PhoneBook) { '담당자 연락처' } else { '부서 담당자 조회' }
 $dialog = New-WorkLookupDialog $title 685 375
 $query = New-Object Windows.Forms.TextBox
 $query.SetBounds(12,12,424,24)
 $query.Anchor = 'Top,Left,Right'
 $query.AccessibleName = '공장, 담당자 이름 또는 전화번호 검색'
 $dialog.Controls.Add($query)
 $import = New-Button '명단 가져오기' $dialog 448 10 122 28 '#D9E7FA'
 $import.Anchor = 'Top,Right'
 $status = New-WorkStatus $dialog 47 '공장, 담당자 이름 또는 전화번호로 검색하세요.'
 $grid = New-WorkLookupGrid $dialog 74 286 @('공장','담당자','직책','전화번호')
 $grid.Columns[0].FillWeight = 148
 $grid.Columns[1].FillWeight = 81
 $grid.Columns[2].FillWeight = 60
 $grid.Columns[3].FillWeight = 108
 $grid.Columns[0].Visible = !$PhoneBook
 $state = @{ Contacts=@(); RosterRevision=0; RosterScope=''; PlantRoster=$false; SelectionKey='' }
 $render = {
  param([switch]$Suggest)
  $grid.Rows.Clear()
  $lookupKey = Get-DepartmentSearchKey $query.Text
  $terms = @($query.Text.Trim() -split '\s+' | ForEach-Object { Get-DepartmentSearchKey $_ } | Where-Object { $_ })
  $namesWithPhones = @{}
  foreach ($contact in $state.Contacts) {
   if ($contact.Phone) { $namesWithPhones[(Get-DepartmentSearchKey $contact.Name)] = $true }
  }
  $results = @(foreach ($contact in $state.Contacts) {
   $department = Get-DepartmentSearchKey $contact.Department
   if (!$PhoneBook -and $contact.Department -notin @('1공장','2·3공장')) { continue }
   $name = Get-DepartmentSearchKey $contact.Name
   if ($PhoneBook -and !$contact.Phone -and $namesWithPhones.ContainsKey($name)) { continue }
   $key = if ($PhoneBook) { $name } else { Get-DepartmentContactKey $contact }
   if ($state.SelectionKey -and $state.SelectionKey -ne $key) { continue }
   $aliases = @($contact.Aliases -split '\|' | ForEach-Object { Get-DepartmentSearchKey $_ })
   $phone = Get-DepartmentSearchKey $contact.Phone
   $exact = $lookupKey -and ($lookupKey -eq $department -or $lookupKey -eq $name -or $lookupKey -eq $phone -or $lookupKey -in $aliases)
   $searchable = (@($department,$name,$phone,(Get-DepartmentSearchKey $contact.Role)) + $aliases) -join ' '
   $prefix = $lookupKey -and ($department.StartsWith($lookupKey,[StringComparison]::Ordinal) -or $name.StartsWith($lookupKey,[StringComparison]::Ordinal))
   $matched = $true
   foreach ($term in $terms) {
    if (!$searchable.Contains($term)) { $matched = $false; break }
   }
   if ($exact -or $matched) { [pscustomobject]@{Exact=[bool]$exact;Prefix=[bool]$prefix;Key=$key;Contact=$contact} }
  })
  $ranked = @($results | Sort-Object @{Expression='Exact';Descending=$true},@{Expression='Prefix';Descending=$true},@{Expression={if($PhoneBook){$_.Contact.Name}else{$_.Contact.Department}}})
  if ($PhoneBook) {
   $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
   $ranked = @(foreach ($entry in $ranked) {
    if ($seen.Add($entry.Key+'|'+(Get-DepartmentSearchKey $entry.Contact.Phone))) { $entry }
   })
  }
  foreach ($result in $ranked) {
   $contact = $result.Contact
   $phoneText = if ($contact.Phone) { $contact.Phone } else { '미등록' }
   [void]$grid.Rows.Add([object[]]@($contact.Department,$contact.Name,$contact.Role,$phoneText))
  }
  if ($Suggest) {
   $choices = @(foreach ($result in ($ranked | Select-Object -First 8)) {
    $contact = $result.Contact
    $value = if ($PhoneBook -or !$contact.Department) { $contact.Name } else { $contact.Department }
    $label = if ($PhoneBook -or !$contact.Department) { $contact.Name+' · '+$contact.Role }
              else { $contact.Department+' · '+$contact.Name }
    [pscustomobject]@{Label=$label;Value=$value;Key=$result.Key}
   })
   Show-WorkSuggestions $departmentSuggestions $choices
  }
  $status.Text = if (!$state.Contacts.Count) { '명단 가져오기를 눌러 담당자 CSV를 등록하세요.' }
                 elseif ($PhoneBook -and !$namesWithPhones.Count) { '저장된 전화번호가 없습니다. 최신 담당자 CSV를 가져오세요.' }
                 elseif (!$ranked.Count) { '등록된 명단에서 일치하는 항목이 없습니다.' }
                 elseif ($PhoneBook -and !($ranked | Where-Object { $_.Contact.Phone } | Select-Object -First 1)) { '이름은 등록되어 있습니다. 전화번호가 있는 담당자 CSV를 가져오세요.' }
                 else {
                  $label = if ($state.RosterRevision) {
                   [datetime]::ParseExact([string]$state.RosterRevision, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture).ToString('yyyy-MM-dd')+' 명단 반영'
                  } else { '등록된 명단 기준' }
                  '검색 결과 '+$ranked.Count+'개 · '+$label
                 }
 }
 $departmentSuggestions = New-WorkSuggestions $dialog $query '공장 및 담당자 추천' {
  param($choice)
  $state.SelectionKey = $choice.Key
  & $render
 }
 $query.Add_TextChanged({
  if ($departmentSuggestions.Choosing) { return }
  $state.SelectionKey = ''
  & $render -Suggest
 })
 $import.Add_Click({
  $picker = New-Object Windows.Forms.OpenFileDialog
  try {
   $picker.Filter = '담당자 명단 CSV (*.csv)|*.csv'
   if ($picker.ShowDialog($dialog) -ne 'OK') { return }
   $rows = @(Read-DepartmentRoster $picker.FileName)
   $fileRevision = Get-DepartmentRosterRevision $rows
   $scope = Get-DepartmentRosterScope $rows $fileRevision
   $revision = [Math]::Max($state.RosterRevision, $fileRevision)
   $savedScope = if ($fileRevision -ge $state.RosterRevision -and $scope) { $scope } else { $state.RosterScope }
   $updated = @(Merge-DepartmentRoster $state.Contacts $rows -Scope $scope)
   Save-DepartmentRoster $contactFile $state $updated $revision $savedScope
   $state.SelectionKey = ''
   & $render
   if ($PhoneBook -and !($updated | Where-Object { $_.Phone } | Select-Object -First 1)) {
    $status.Text = '이 파일에 전화번호가 없습니다. 최신 담당자 CSV를 선택하세요.'
   }
  } catch { $status.Text = $_.Exception.Message }
  finally { $picker.Dispose() }
 })
 try {
  try {
   $downloadIssue = Initialize-DepartmentRoster $contactFile $state
   & $render
   if ($downloadIssue) { $status.Text = $downloadIssue }
  } catch { $status.Text = '저장된 명단을 읽을 수 없습니다. '+$_.Exception.GetBaseException().Message }
  [void]$dialog.ShowDialog($form)
 } finally { $dialog.Dispose() }
}

function Edit-Macro([int]$i){
 $d=New-Object Windows.Forms.Form;$d.Text='즐겨찾기 등록';$d.StartPosition='CenterParent';$d.ClientSize=New-Object Drawing.Size(420,180);$d.Font=$form.Font
 $l=New-Object Windows.Forms.Label;$l.Text='이름';$l.SetBounds(15,15,370,22);$d.Controls.Add($l)
 $n=New-Object Windows.Forms.TextBox;$n.SetBounds(15,40,390,28);$d.Controls.Add($n)
 $l2=New-Object Windows.Forms.Label;$l2.Text='주소';$l2.SetBounds(15,75,370,22);$d.Controls.Add($l2)
 $u=New-Object Windows.Forms.TextBox;$u.SetBounds(15,100,390,28);$d.Controls.Add($u)
 if($i -ge 0){$n.Text=$macros[$i].Name;$u.Text=$macros[$i].Urls[0]}
 $ok=New-Button '저장' $d 310 140 95 30 '#186751' 'White';$cancel=New-Button '취소' $d 205 140 95 30;$ok.DialogResult='OK';$cancel.DialogResult='Cancel';$d.AcceptButton=$ok;$d.CancelButton=$cancel
 if($d.ShowDialog($form)-eq'OK'){try{$name=$n.Text.Trim();if(!$name){throw '이름을 입력하세요.'};$item=[pscustomobject]@{Name=$name;Urls=@((Convert-Url $u.Text));Icon=$name.Substring(0,1)};if($i -lt 0){$script:macros+=@($item)}else{$script:macros[$i]=$item};Save-Json $macroFile $macros;Render-Favorites}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message)}}
 $d.Dispose()
}
function Edit-Phrase([int]$i){
 $d=New-Object Windows.Forms.Form;$d.Text='자동 입력 문구';$d.StartPosition='CenterParent';$d.ClientSize=New-Object Drawing.Size(440,330);$d.Font=$form.Font
 $l=New-Object Windows.Forms.Label;$l.Text='버튼 이름';$l.SetBounds(15,14,400,22);$d.Controls.Add($l)
 $n=New-Object Windows.Forms.TextBox;$n.SetBounds(15,38,410,28);$d.Controls.Add($n)
 $l2=New-Object Windows.Forms.Label;$l2.Text='입력할 내용';$l2.SetBounds(15,78,400,22);$d.Controls.Add($l2)
 $v=New-Object Windows.Forms.TextBox;$v.SetBounds(15,102,410,165);$v.Multiline=$true;$v.ScrollBars='Vertical';$v.AcceptsReturn=$true;$d.Controls.Add($v)
 if($i -ge 0){$n.Text=$phrases[$i].Name;$v.Text=$phrases[$i].Text}
 $ok=New-Button '저장' $d 330 285 95 30 '#186751' 'White';$cancel=New-Button '취소' $d 225 285 95 30;$ok.DialogResult='OK';$cancel.DialogResult='Cancel';$d.AcceptButton=$ok;$d.CancelButton=$cancel
 if ($d.ShowDialog($palette) -eq 'OK') {
  if (!$n.Text.Trim() -or !$v.Text) { [void][Windows.Forms.MessageBox]::Show('이름과 내용을 입력하세요.') }
  else {
   $item = [pscustomobject]@{Name=$n.Text.Trim();Text=$v.Text;Pinned=$false;LastUsed=0L}
   if ($i -lt 0) { $script:phrases += @($item) }
   else {
    $item.Pinned = [bool]$phrases[$i].Pinned
    $item.LastUsed = [long]$phrases[$i].LastUsed
    $script:phrases[$i] = $item
   }
   Save-Json $phraseFile $phrases
   Render-Phrases
  }
 }
 $d.Dispose()
}
function Render-Favorites{
 $favPanel.Controls.Clear()
 for($i=0;$i -lt $macros.Count;$i++){
  $idx=$i;$m=$macros[$idx];$b=New-RibbonItem ([string]$m.Name) 0xE734 $favPanel;$b.Tag=[string]$m.Urls[0];$b.Add_Click({param($sender,$eventArgs);if($sender -and $sender.Tag){Navigate ([string]$sender.Tag)}})
  $menu=New-Object Windows.Forms.ContextMenuStrip;$e=$menu.Items.Add('수정');$e.Tag=$idx;$e.Add_Click({param($sender,$e);Edit-Macro $sender.Tag});$r=$menu.Items.Add('삭제');$r.Tag=$idx;$r.Add_Click({param($sender,$e);$ix=$sender.Tag;$script:macros=@(for($j=0;$j -lt $macros.Count;$j++){if($j-ne$ix){$macros[$j]}});Save-Json $macroFile $macros;Render-Favorites});$b.ContextMenuStrip=$menu
  $newTabItem = $menu.Items.Add('새 탭에서 열기')
  $newTabItem.Tag = $b.Tag
  $newTabItem.Add_Click({ param($sender,$eventArgs) Open-BrowserTab ([string]$sender.Tag) })
  $loginTabItem = $menu.Items.Add('로그인 기억 탭에서 열기')
  $loginTabItem.Tag = $b.Tag
  $loginTabItem.Enabled = Test-LoginTabAddress ([string]$b.Tag)
  $loginTabItem.Add_Click({ param($sender,$eventArgs) Open-BrowserTab ([string]$sender.Tag) -RememberLogin })
 }
 Finish-RibbonList $favPanel
}
function Insert-Phrase($text){
 $json=ConvertTo-Json -Compress -InputObject ([string]$text)
 $js="(()=>{const t=$json,e=document.activeElement;if(e&&(e.isContentEditable||/^(INPUT|TEXTAREA)$/.test(e.tagName))){if(e.isContentEditable){document.execCommand('insertText',false,t)}else{const a=e.selectionStart??e.value.length,b=e.selectionEnd??e.value.length;e.setRangeText(t,a,b,'end')}e.dispatchEvent(new Event('input',{bubbles:true}));return}navigator.clipboard.writeText(t).catch(()=>{})})()"
 [void]$script:activeWeb.CoreWebView2.ExecuteScriptAsync($js)
}
function Render-Phrases([int]$selectedPhrase = -1) {
 $query = $search.Text.Trim()
 $phraseList.SuspendLayout()
 try {
  $phraseList.Rows.Clear()
  $matching = @(for ($i = 0; $i -lt $phrases.Count; $i++) {
   $phrase = $phrases[$i]
   if ($query -and ([string]$phrase.Name).IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -lt 0 -and
       ([string]$phrase.Text).IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
   [pscustomobject]@{Index=$i;Pinned=[bool]$phrase.Pinned;LastUsed=[long]$phrase.LastUsed}
  })
  $sorted = @($matching | Sort-Object @{Expression='Pinned';Descending=$true},@{Expression='LastUsed';Descending=$true},Index)
  $selectedCell = $null
  foreach ($item in $sorted) {
   $name = [string]$phrases[$item.Index].Name
   $label = if ($item.LastUsed -and !$item.Pinned) { "최근  $name" } else { $name }
   $star = if ($item.Pinned) { '★' } else { '☆' }
   $rowIndex = $phraseList.Rows.Add([object[]]@($label,$star))
   $row = $phraseList.Rows[$rowIndex]
   $row.Tag = $item.Index
   $row.Cells[0].ToolTipText = $name
   $row.Cells[1].ToolTipText = if ($item.Pinned) { '고정 해제' } else { '위에 고정' }
   if ($item.Index -eq $selectedPhrase) { $selectedCell = $row.Cells[1] }
  }
  if ($null -ne $selectedCell) { $phraseList.CurrentCell = $selectedCell }
 } finally {
  $phraseList.ResumeLayout()
 }
 if ($phraseList.Rows.Count) {
  $phraseHint.Text = '문구 클릭: 입력   ☆ 클릭: 고정 또는 해제'
 } elseif ($query) {
  $phraseHint.Text = '검색 결과가 없습니다.'
 } else {
  $phraseHint.Text = '+ 추가를 눌러 문구를 저장하세요.'
 }
}

function Toggle-PhrasePalette($target = $null) {
 if ($palette.Visible) {
  $palette.Hide()
  return
 }
 $script:phraseTarget = $target
 if ($null -ne $target) {
  $point = [Windows.Forms.Cursor]::Position
  $area = [Windows.Forms.Screen]::FromHandle($target.Window).WorkingArea
 } else {
  $anchor = if ($paletteButton.Visible) { $paletteButton } else { $lookupButton }
  $point = $anchor.PointToScreen([Drawing.Point]::new(0, $anchor.Height + 5))
  $area = [Windows.Forms.Screen]::FromControl($anchor).WorkingArea
 }
 $x = [Math]::Max($area.Left, [Math]::Min($point.X, $area.Right - $palette.Width))
 $y = [Math]::Max($area.Top, [Math]::Min($point.Y, $area.Bottom - $palette.Height))
 $palette.Location = [Drawing.Point]::new($x, $y)
 Render-Phrases
 $palette.TopMost = $null -ne $target
 if ($null -ne $target) {
  $palette.Owner = $null
  $palette.Show()
 } else {
  $palette.Show($form)
 }
 $palette.Activate()
 [void]$search.Focus()
 $search.SelectAll()
}

function Record-PhraseUse($phrase) {
 $phrase | Add-Member -MemberType NoteProperty -Name LastUsed -Value ([datetime]::UtcNow.Ticks) -Force
 try { Save-Json $phraseFile $phrases } catch {}
}

function Use-PalettePhrase([int]$index) {
 $phrase = $phrases[$index]
 $text = [string]$phrase.Text
 $target = $script:phraseTarget
 $script:phraseTarget = $null
 if (!$text) { return }
 if ($null -eq $target -and !('PalettePasteTarget' -as [type])) {
  $palette.Hide()
  if ($script:activeWeb.CoreWebView2) {
   [void]$script:activeWeb.Focus()
   Insert-Phrase $text
   Record-PhraseUse $phrase
  }
  return
 }
 $prepare = $null
 if ($null -eq $target) {
  $target = [PalettePasteTarget]::ForWindow($form.Handle)
  $prepare = [Action]{ [void]$script:activeWeb.Focus() }
 }
 $result = $target.Paste($text, $prepare)
 if ($result -eq 'ClipboardUnavailable') {
  if ($null -eq $prepare) { $script:phraseTarget = $target }
  [void][Windows.Forms.MessageBox]::Show($palette, '클립보드를 사용할 수 없습니다. 잠시 뒤 문구를 다시 선택하세요.', '자동 입력 팔레트')
  return
 }
 Record-PhraseUse $phrase
 $palette.Hide()
 if ($result -eq 'Copied') {
  [void][Windows.Forms.MessageBox]::Show('문구를 복사했습니다. 입력할 칸에서 Ctrl+V를 누르세요.', '자동 입력 팔레트')
 }
}

function Start-PaletteHotkey {
 try {
  Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
  $references = @('System.dll', 'System.Windows.Forms.dll',
   [System.Windows.Automation.AutomationElement].Assembly.Location,
   [System.Windows.Automation.ControlType].Assembly.Location)
  Add-Type -ReferencedAssemblies $references -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Forms;

internal static class PaletteWindows {
    [StructLayout(LayoutKind.Sequential)]
    internal struct MouseInput {
        internal int X, Y;
        internal uint Data, Flags, Time;
        internal UIntPtr Extra;
    }
    [StructLayout(LayoutKind.Sequential)]
    internal struct KeyInput {
        internal ushort Key, Scan;
        internal uint Flags, Time;
        internal UIntPtr Extra;
    }
    [StructLayout(LayoutKind.Explicit)]
    internal struct InputData {
        [FieldOffset(0)] internal MouseInput Mouse;
        [FieldOffset(0)] internal KeyInput Key;
    }
    [StructLayout(LayoutKind.Sequential)]
    internal struct Input {
        internal uint Type;
        internal InputData Data;
    }
    [DllImport("user32.dll")] internal static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] internal static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] internal static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] internal static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    internal static extern int GetClassName(IntPtr window, StringBuilder name, int capacity);
    [DllImport("user32.dll")] internal static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] internal static extern uint SendInput(uint count, [In] Input[] input, int size);
    [DllImport("user32.dll", SetLastError = true)]
    internal static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] internal static extern bool UnregisterHotKey(IntPtr window, int id);

    private static Input KeyEvent(ushort key, bool up) {
        Input input = new Input();
        input.Type = 1;
        input.Data.Key.Key = key;
        input.Data.Key.Flags = up ? 2u : 0u;
        return input;
    }

    internal static bool ControlShortcut(ushort key) {
        Input[] keys = { KeyEvent(0x11, false), KeyEvent(key, false), KeyEvent(key, true), KeyEvent(0x11, true) };
        int size = Marshal.SizeOf(typeof(Input));
        uint sent = SendInput((uint)keys.Length, keys, size);
        if (sent > 0 && sent < keys.Length) {
            Input[] release = { KeyEvent(key, true), KeyEvent(0x11, true) };
            SendInput((uint)release.Length, release, size);
        }
        return sent == keys.Length;
    }

    internal static bool ModifiersHeld() {
        return GetAsyncKeyState(0x10) < 0 || GetAsyncKeyState(0x11) < 0 ||
            GetAsyncKeyState(0x12) < 0 || GetAsyncKeyState(0x5B) < 0 || GetAsyncKeyState(0x5C) < 0;
    }
}

public sealed class PalettePasteTarget {
    public enum PasteResult { Sent, Copied, ClipboardUnavailable }
    public IntPtr Window { get; private set; }
    private readonly uint process, thread;
    private AutomationElement edit;
    private bool explorerSearch;

    private PalettePasteTarget(IntPtr window) {
        Window = window;
        thread = PaletteWindows.GetWindowThreadProcessId(window, out process);
    }

    public static PalettePasteTarget ForWindow(IntPtr window) { return new PalettePasteTarget(window); }

    public static PalettePasteTarget Capture(IntPtr browser, IntPtr palette) {
        IntPtr window = PaletteWindows.GetForegroundWindow();
        if (window == IntPtr.Zero || window == browser || window == palette ||
            Control.FromHandle(window) != null) return null;
        PalettePasteTarget target = new PalettePasteTarget(window);
        StringBuilder name = new StringBuilder(64);
        PaletteWindows.GetClassName(window, name, name.Capacity);
        bool explorer = name.ToString() == "CabinetWClass" || name.ToString() == "ExploreWClass";
        target.edit = Probe(delegate {
            if (!target.IsFocused()) return null;
            AutomationElement element = AutomationElement.FocusedElement;
            return element != null && element.Current.ControlType == ControlType.Edit ? element : null;
        }, 250);
        if (explorer)
            target.explorerSearch = target.edit == null || Probe(delegate { return IsSearchEdit(target.edit); }, 250);
        return target;
    }

    private bool IsFocused() {
        uint currentProcess;
        return PaletteWindows.GetForegroundWindow() == Window &&
            PaletteWindows.GetWindowThreadProcessId(Window, out currentProcess) == thread &&
            currentProcess == process;
    }

    // External accessibility providers can be slow. Keep their calls off the UI thread,
    // and never read the contents of the target field.
    private static T Probe<T>(Func<T> read, int wait) {
        Task<T> task = Task.Factory.StartNew(delegate {
            try { return read(); } catch (Exception) { return default(T); }
        });
        return task.Wait(wait) ? task.Result : default(T);
    }

    private static bool IsSearchEdit(AutomationElement element) {
        if (element == null || element.Current.ControlType != ControlType.Edit) return false;
        for (int depth = 0; element != null && depth < 5; depth++, element = TreeWalker.RawViewWalker.GetParent(element)) {
            var info = element.Current;
            if (info.ControlType == ControlType.Window) return false;
            string label = (info.Name ?? "") + " " + info.AutomationId + " " + info.ClassName;
            if (label.IndexOf("검색", StringComparison.Ordinal) >= 0 ||
                label.IndexOf("search", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        }
        return false;
    }

    private bool RestoreInput() {
        if (edit == null && !explorerSearch) return true;
        if (edit != null && Probe(delegate {
            if (!IsFocused()) return false;
            return Automation.Compare(edit, AutomationElement.FocusedElement);
        }, 250)) return true;
        if (explorerSearch) {
            if (!IsFocused() || PaletteWindows.ModifiersHeld() || !PaletteWindows.ControlShortcut(0x45)) return false;
            return Probe(delegate {
                for (int attempt = 0; attempt < 8 && IsFocused(); attempt++) {
                    if (IsSearchEdit(AutomationElement.FocusedElement)) return true;
                    Thread.Sleep(35);
                }
                return false;
            }, 400);
        }
        return Probe(delegate {
            if (!IsFocused()) return false;
            edit.SetFocus();
            return IsFocused() && Automation.Compare(edit, AutomationElement.FocusedElement);
        }, 250);
    }

    public static bool CopyText(string text) {
        try {
            using (MemoryStream exclude = new MemoryStream(new byte[4])) {
                DataObject data = new DataObject();
                data.SetData(DataFormats.UnicodeText, true, text);
                data.SetData("ExcludeClipboardContentFromMonitorProcessing", false, exclude);
                Clipboard.SetDataObject(data, true, 8, 25);
            }
            return true;
        } catch (ExternalException) {
            return false;
        }
    }

    public PasteResult Paste(string text, Action prepareInput) {
        if (!CopyText(text)) return PasteResult.ClipboardUnavailable;
        uint currentProcess;
        if (thread == 0 || !PaletteWindows.IsWindow(Window) ||
            PaletteWindows.GetWindowThreadProcessId(Window, out currentProcess) != thread ||
            currentProcess != process) return PasteResult.Copied;
        PaletteWindows.SetForegroundWindow(Window);
        for (int attempt = 0; attempt < 16 && !IsFocused(); attempt++) Thread.Sleep(20);
        if (!IsFocused()) return PasteResult.Copied;
        if (prepareInput != null) prepareInput();
        for (int attempt = 0; attempt < 10 && PaletteWindows.ModifiersHeld(); attempt++) Thread.Sleep(20);
        return IsFocused() && !PaletteWindows.ModifiersHeld() && RestoreInput() &&
            IsFocused() && !PaletteWindows.ModifiersHeld() && PaletteWindows.ControlShortcut(0x56)
            ? PasteResult.Sent : PasteResult.Copied;
    }
}

public sealed class PaletteHotkey : NativeWindow, IDisposable {
    public event EventHandler Pressed;
    public PaletteHotkey() {
        CreateParams parameters = new CreateParams();
        parameters.Parent = new IntPtr(-3);
        CreateHandle(parameters);
        if (!PaletteWindows.RegisterHotKey(Handle, 1, 0x4003, 0x50)) {
            int error = Marshal.GetLastWin32Error();
            DestroyHandle();
            throw new Win32Exception(error);
        }
    }
    protected override void WndProc(ref Message message) {
        if (message.Msg == 0x0312 && message.WParam == new IntPtr(1)) {
            EventHandler handler = Pressed;
            if (handler != null) handler(this, EventArgs.Empty);
            return;
        }
        base.WndProc(ref message);
    }
    public void Dispose() {
        if (Handle == IntPtr.Zero) return;
        PaletteWindows.UnregisterHotKey(Handle, 1);
        DestroyHandle();
    }
}
'@
  $script:paletteHotkey = [PaletteHotkey]::new()
  $script:paletteHotkey.add_Pressed({
   if ([Windows.Forms.Form]::ActiveForm -and
       [Windows.Forms.Form]::ActiveForm -ne $form -and
       [Windows.Forms.Form]::ActiveForm -ne $palette) { return }
   $target = [PalettePasteTarget]::Capture($form.Handle, $palette.Handle)
   Toggle-PhrasePalette $target
  })
  $tooltips.SetToolTip($paletteButton, '자동 입력 팔레트 (Ctrl+Alt+P)')
 } catch {
  if ($null -ne $script:paletteHotkey) { $script:paletteHotkey.Dispose() }
  $tooltips.SetToolTip($paletteButton, '자동 입력 팔레트 (Windows 단축키 등록 실패)')
 }
}

$phraseMenu = New-Object Windows.Forms.ContextMenuStrip
$editPhraseItem = $phraseMenu.Items.Add('수정')
$deletePhraseItem = $phraseMenu.Items.Add('삭제')
$editPhraseItem.Add_Click({
 if ($phraseList.CurrentRow) { Edit-Phrase $phraseList.CurrentRow.Tag }
})
$deletePhraseItem.Add_Click({
 if (!$phraseList.CurrentRow) { return }
 $index = $phraseList.CurrentRow.Tag
 $script:phrases = @(for ($i = 0; $i -lt $phrases.Count; $i++) {
  if ($i -ne $index) { $phrases[$i] }
 })
 Save-Json $phraseFile $phrases
 Render-Phrases
})
$phraseList.ContextMenuStrip = $phraseMenu
$phraseMenu.Add_Opening({
 param($sender,$eventArgs)
 $eventArgs.Cancel = $null -eq $phraseList.CurrentRow
})
function Invoke-PaletteCell([int]$row,[int]$column) {
 if ($row -lt 0 -or $column -lt 0 -or $row -ge $phraseList.Rows.Count) { return }
 $index = $phraseList.Rows[$row].Tag
 if ($column -eq 0) { Use-PalettePhrase $index; return }
 $phrase = $phrases[$index]
 $wasPinned = [bool]$phrase.Pinned
 $phrase | Add-Member -MemberType NoteProperty -Name Pinned -Value (!$wasPinned) -Force
 try {
  Save-Json $phraseFile $phrases
 } catch {
  $phrase.Pinned = $wasPinned
  $phraseHint.Text = '고정 설정을 저장하지 못했습니다.'
  return
 }
 Render-Phrases $index
}
$phraseList.Add_CellMouseDown({
 param($sender, $eventArgs)
 if ($eventArgs.Button -eq 'Right' -and $eventArgs.RowIndex -ge 0) {
  $sender.CurrentCell = $sender.Rows[$eventArgs.RowIndex].Cells[0]
 }
})
$phraseList.Add_MouseDown({
 param($sender, $eventArgs)
 if ($eventArgs.Button -eq 'Right' -and $sender.HitTest($eventArgs.X,$eventArgs.Y).RowIndex -lt 0) {
  $sender.CurrentCell = $null
 }
})
$phraseList.Add_CellMouseClick({
 param($sender, $eventArgs)
 if ($eventArgs.Button -eq 'Left') { Invoke-PaletteCell $eventArgs.RowIndex $eventArgs.ColumnIndex }
})
$phraseList.Add_PreviewKeyDown({
 param($sender, $eventArgs)
 if ($eventArgs.KeyCode -eq 'Enter') { $eventArgs.IsInputKey = $true }
})
$phraseList.Add_KeyDown({
 param($sender, $eventArgs)
 if (($eventArgs.KeyCode -eq 'Enter' -or $eventArgs.KeyCode -eq 'Space') -and $sender.CurrentCell) {
  $eventArgs.SuppressKeyPress = $true
  Invoke-PaletteCell $sender.CurrentCell.RowIndex $sender.CurrentCell.ColumnIndex
 }
})

function Get-BackupKey([byte[]]$salt,[string]$password=$script:sessionPassword) {
 $derive=New-Object Security.Cryptography.Rfc2898DeriveBytes($password,$salt,310000)
 try{return $derive.GetBytes(64)}finally{$derive.Dispose()}
}
function Test-BackupKey([byte[]]$keys,[byte[]]$body,[byte[]]$tag) {
 $hmac = [Security.Cryptography.HMACSHA256]::new([byte[]]$keys[32..63])
 try { $expected = $hmac.ComputeHash($body) } finally { $hmac.Dispose() }
 $difference = 0
 for ($i=0; $i -lt $expected.Length; $i++) { $difference = $difference -bor ($tag[$i] -bxor $expected[$i]) }
 return $difference -eq 0
}
function Request-BackupPassword {
 $dialog = New-Object Windows.Forms.Form
 $dialog.Text = '백업 비밀번호 입력'
 $dialog.ClientSize = New-Object Drawing.Size(400,132)
 $dialog.StartPosition = 'CenterParent'
 $dialog.FormBorderStyle = 'FixedDialog'
 $dialog.MaximizeBox = $false
 $dialog.MinimizeBox = $false
 $dialog.ShowInTaskbar = $false
 $dialog.Font = $form.Font
 $dialog.BackColor = '#F0F5F1'
 $password = New-PasswordField $dialog '백업을 저장할 때 사용한 비밀번호' 16 360
 $confirm = New-Button '가져오기' $dialog 270 81 110 32 '#186751' 'White'
 $cancel = New-Button '취소' $dialog 150 81 110 32
 $confirm.DialogResult = 'OK'
 $cancel.DialogResult = 'Cancel'
 $dialog.AcceptButton = $confirm
 $dialog.CancelButton = $cancel
 $dialog.ActiveControl = $password
 try { if ($dialog.ShowDialog($form) -eq 'OK') { return $password.Text } }
 finally { $password.Clear(); $dialog.Dispose() }
}
function Save-Settings {
 [IO.Directory]::CreateDirectory($root)|Out-Null
 $obj=@{BackupFolder=$script:backupFolder}|ConvertTo-Json -Compress
 [IO.File]::WriteAllText($settingsFile,$obj,(New-Object Text.UTF8Encoding($false)))
}
function Show-StorageSettings {
 $d=New-Object Windows.Forms.Form;$d.Text='저장 위치';$d.StartPosition='CenterParent';$d.ClientSize=New-Object Drawing.Size(720,230);$d.Font=$form.Font;$d.BackColor='#F0F5F1'
 $localLabel=New-Object Windows.Forms.Label;$localLabel.Text='이 PC 저장 위치 (Windows 계정으로 암호화)';$localLabel.SetBounds(18,18,650,24);$d.Controls.Add($localLabel)
 $localPath=New-Object Windows.Forms.TextBox;$localPath.SetBounds(18,44,560,28);$localPath.ReadOnly=$true;$localPath.Text=$root;$d.Controls.Add($localPath)
 $open=New-Button '폴더 열기' $d 590 42 110 32;$open.Add_Click({[IO.Directory]::CreateDirectory($root)|Out-Null;Start-Process explorer.exe -ArgumentList $root})
 $backupLabel=New-Object Windows.Forms.Label;$backupLabel.Text='다른 PC로 옮기는 암호화 백업 파일의 저장 위치';$backupLabel.SetBounds(18,91,650,24);$d.Controls.Add($backupLabel)
 $backupPath=New-Object Windows.Forms.TextBox;$backupPath.SetBounds(18,117,560,28);$backupPath.Text=$script:backupFolder;$d.Controls.Add($backupPath)
 $browse=New-Button '폴더 선택' $d 590 115 110 32;$browse.Add_Click({$pick=New-Object Windows.Forms.FolderBrowserDialog;$pick.Description='암호화 백업 파일을 저장할 폴더를 선택하세요.';if(Test-Path $backupPath.Text){$pick.SelectedPath=$backupPath.Text};if($pick.ShowDialog($d)-eq'OK'){$backupPath.Text=$pick.SelectedPath};$pick.Dispose()})
 $save=New-Button '저장' $d 605 175 95 32 '#186751' 'White';$cancel=New-Button '닫기' $d 500 175 95 32;$save.Add_Click({if(-not [IO.Path]::IsPathRooted($backupPath.Text)){[void][Windows.Forms.MessageBox]::Show($d,'백업 폴더 경로를 선택하세요.','경로 확인');return};$script:backupFolder=$backupPath.Text.Trim();[IO.Directory]::CreateDirectory($script:backupFolder)|Out-Null;Save-Settings;[void][Windows.Forms.MessageBox]::Show($d,('백업 위치를 저장했습니다.'+[Environment]::NewLine+$script:backupFolder),'저장 완료');$d.Close()})
 $cancel.Add_Click({$d.Close()});[void]$d.ShowDialog($form);$d.Dispose()
}
function Export-Backup {
 try{[IO.Directory]::CreateDirectory($script:backupFolder)|Out-Null}catch{[void][Windows.Forms.MessageBox]::Show($form,('백업 폴더에 접근할 수 없습니다.'+[Environment]::NewLine+$script:backupFolder),'경로 오류');return}
 $target=Join-Path $script:backupFolder ('PersonalMacroBrowser-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.pmb')
 $payload=@{version=1;macros=@($macros);phrases=@($phrases);profile=$personalInfo}|ConvertTo-Json -Depth 8 -Compress
 $plain=[Text.Encoding]::UTF8.GetBytes($payload)
 $salt=New-Object byte[] 16;$iv=New-Object byte[] 16
 $rng=[Security.Cryptography.RandomNumberGenerator]::Create();$rng.GetBytes($salt);$rng.GetBytes($iv);$rng.Dispose()
 $keys=Get-BackupKey $salt
 $aes=[Security.Cryptography.Aes]::Create();$aes.KeySize=256;$aes.Mode='CBC';$aes.Padding='PKCS7';$aes.Key=$keys[0..31];$aes.IV=$iv
 try{
  $encryptor=$aes.CreateEncryptor();$cipher=$encryptor.TransformFinalBlock($plain,0,$plain.Length)
  $body=[byte[]]($salt+$iv+$cipher)
  $hmac=[Security.Cryptography.HMACSHA256]::new([byte[]]$keys[32..63])
  try{$tag=$hmac.ComputeHash($body)}finally{$hmac.Dispose()}
  [IO.File]::WriteAllBytes($target,[byte[]]([Text.Encoding]::ASCII.GetBytes('PMB1')+$body+$tag))
  [void][Windows.Forms.MessageBox]::Show($form,('암호화 백업을 저장했습니다.'+[Environment]::NewLine+$target+[Environment]::NewLine+'가져올 때 이 백업을 저장한 당시의 비밀번호를 사용하세요.'),'백업 완료')
 }catch{[void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'백업 실패')}
 finally{$aes.Dispose();[Array]::Clear($keys,0,$keys.Length);[Array]::Clear($plain,0,$plain.Length)}
}
function Import-Backup {
 $dialog=New-Object Windows.Forms.OpenFileDialog;$dialog.Filter='개인 브라우저 암호화 백업 (*.pmb)|*.pmb';$dialog.InitialDirectory=$script:backupFolder;$dialog.RestoreDirectory=$true
 if($dialog.ShowDialog($form)-ne'OK'){$dialog.Dispose();return}
 try{
  $data=[IO.File]::ReadAllBytes($dialog.FileName)
  if($data.Length -lt 84 -or ($data.Length-68)%16 -ne 0 -or [Text.Encoding]::ASCII.GetString($data,0,4) -ne 'PMB1'){throw '백업 파일 형식이 올바르지 않습니다.'}
  $salt=[byte[]]$data[4..19];$iv=[byte[]]$data[20..35];$tag=[byte[]]$data[($data.Length-32)..($data.Length-1)]
  $body=[byte[]]$data[4..($data.Length-33)]
  $keys=Get-BackupKey $salt
  if (!(Test-BackupKey $keys $body $tag)) {
   [Array]::Clear($keys,0,$keys.Length)
   $backupPassword = Request-BackupPassword
   if (!$backupPassword) { return }
   try { $keys = Get-BackupKey $salt $backupPassword }
   finally { $backupPassword = $null }
   if (!(Test-BackupKey $keys $body $tag)) { throw '백업 비밀번호가 다르거나 파일이 손상되었습니다.' }
  }
  $cipher=[byte[]]$data[36..($data.Length-33)]
  $aes=[Security.Cryptography.Aes]::Create();$aes.KeySize=256;$aes.Mode='CBC';$aes.Padding='PKCS7';$aes.Key=$keys[0..31];$aes.IV=$iv
  try{$decryptor=$aes.CreateDecryptor();$plain=$decryptor.TransformFinalBlock($cipher,0,$cipher.Length)}finally{$aes.Dispose()}
  $payload=ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($plain))
  if($payload.version -ne 1){throw '지원하지 않는 백업 버전입니다.'}
  $script:macros=@(Read-FavoriteRows $payload.macros);$script:phrases=@(Expand-Records $payload.phrases);$script:personalInfo=$payload.profile
  $script:backupFolder=Split-Path -Parent $dialog.FileName;Save-Settings
  Save-Json $macroFile $macros;Save-Json $phraseFile $phrases;Save-Json $profileFile $personalInfo
  Render-Favorites;Render-Phrases
  [void][Windows.Forms.MessageBox]::Show($form,'즐겨찾기, 문구, 자동완성 정보를 가져왔습니다.','복원 완료')
 }catch{[void][Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'복원 실패')}
 finally{if($keys){[Array]::Clear($keys,0,$keys.Length)};if($plain){[Array]::Clear($plain,0,$plain.Length)};$dialog.Dispose()}
}
function Edit-Profile {
 $d=New-Object Windows.Forms.Form;$d.Text='내 자동완성 정보';$d.StartPosition='CenterParent';$d.ClientSize=New-Object Drawing.Size(440,340);$d.Font=$form.Font;$d.BackColor='#F0F5F1'
 $fields=@(@('이름','Name'),@('휴대전화','Phone'),@('이메일','Email'),@('주소','Address'))
 $boxes=@{}
 $y=18
 foreach($field in $fields){
  $l=New-Object Windows.Forms.Label;$l.Text=$field[0];$l.SetBounds(18,$y,380,22);$d.Controls.Add($l)
  $b=New-Object Windows.Forms.TextBox;$b.SetBounds(18,$y+24,404,28);$savedProperty=$script:personalInfo.PSObject.Properties[$field[1]];if($savedProperty){$b.Text=[string]$savedProperty.Value};$d.Controls.Add($b);$boxes[$field[1]]=$b
  $y+=70
 }
 $ok=New-Button '저장' $d 327 302 95 30 '#186751' 'White';$cancel=New-Button '취소' $d 222 302 95 30;$ok.DialogResult='OK';$cancel.DialogResult='Cancel';$d.AcceptButton=$ok;$d.CancelButton=$cancel
 if($d.ShowDialog($form)-eq'OK'){
  $script:personalInfo=[pscustomobject]@{Name=$boxes.Name.Text.Trim();Phone=$boxes.Phone.Text.Trim();Email=$boxes.Email.Text.Trim();Address=$boxes.Address.Text.Trim()}
  Save-Json $profileFile $personalInfo
 }
 $d.Dispose()
}
function Fill-Profile {
 $values=@{Name=[string]$personalInfo.Name;Phone=[string]$personalInfo.Phone;Email=[string]$personalInfo.Email;Address=[string]$personalInfo.Address}|ConvertTo-Json -Compress
 $js="(()=>{const v=$values;const map=[['Name',['name','given-name','full-name'],['name','fullname','first_name','firstname']],['Phone',['tel','tel-national'],['phone','mobile','tel']],['Email',['email'],['email']],['Address',['street-address'],['address','street']]];let n=0;for(const [k,autos,names]of map){const val=v[k];if(!val)continue;let els=[];for(const a of autos)els.push(...document.querySelectorAll('[autocomplete='+JSON.stringify(a)+']'));for(const a of names)els.push(...document.querySelectorAll('input[name*='+JSON.stringify(a)+'],input[id*='+JSON.stringify(a)+']'));for(const e of new Set(els)){if(!e.value&&!e.disabled&&e.type!=='hidden'){const setter=Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e),'value')?.set;if(setter)setter.call(e,val);else e.value=val;e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));n++}}}return n})()"
 [void]$script:activeWeb.CoreWebView2.ExecuteScriptAsync($js)
}

$addMacro.Add_Click({Edit-Macro -1});$addPhrase.Add_Click({Edit-Phrase -1});$search.Add_TextChanged({Render-Phrases})
$back.Add_Click({$core=$script:activeWeb.CoreWebView2;if($core -and $core.CanGoBack){$core.GoBack()}})
$forward.Add_Click({$core=$script:activeWeb.CoreWebView2;if($core -and $core.CanGoForward){$core.GoForward()}})
$refresh.Add_Click({$core=$script:activeWeb.CoreWebView2;if($core){$core.Reload()}})
$homeButton.Add_Click({
 $script:gptPendingUrl = ''
 $view = $script:lastPrivateWeb
 if (!$view) { Open-BrowserTab; return }
 $view.Tag.LookupCatalog = ''
 Set-ActiveWebView $view
 Set-BrowserPageViewport 'about:blank'
 if ($view.CoreWebView2) { $view.CoreWebView2.NavigateToString($script:homeHtml) }
})
$go.Add_Click({Navigate $address.Text});$address.Add_KeyDown({if($_.KeyCode-eq'Enter'){Navigate $address.Text}})
$baseUrl='https://raw.githubusercontent.com/jsanghwan-rgb/personal-macro-browser/main'
$appPath=$PSCommandPath
function Check-Update {
 $update.Enabled=$false;$update.Text=[string][char]0xE777;$tooltips.SetToolTip($update,'최신 버전 확인 중…')
 $files=@()
 $applied=@()
 $stamp=[Guid]::NewGuid().ToString('N')
 try {
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  $headers=@{'Cache-Control'='no-cache'}
  $m=Invoke-RestMethod "$baseUrl/update.json" -Headers $headers -TimeoutSec 10
  if([version]$m.version -le [version]'2.7.36'){$tooltips.SetToolTip($update,'이미 최신 버전입니다');return}
  if ($m.appSha -notmatch '^[0-9a-f]{64}$' -or $m.homeSha -notmatch '^[0-9a-f]{64}$') { throw '업데이트 정보의 파일 검증값이 올바르지 않습니다.' }
  $files=@(
   [pscustomobject]@{Name='MacroBrowser.ps1'; Path=$appPath; Hash=$m.appSha}
   [pscustomobject]@{Name='home.html'; Path=(Join-Path $root 'home.html'); Hash=$m.homeSha}
  ) | Where-Object { ![IO.File]::Exists($_.Path) -or (Get-FileHash -LiteralPath $_.Path).Hash -ne $_.Hash }
  $files = @($files)
  if (!$files.Count) { $tooltips.SetToolTip($update,'현재 파일이 최신 업데이트와 일치합니다.'); return }
  foreach($item in $files){
   $tmp=$item.Path+'.'+$stamp+'.update'
   Invoke-WebRequest -UseBasicParsing "$baseUrl/$($item.Name)" -Headers $headers -OutFile $tmp -TimeoutSec 30
   if((Get-FileHash -LiteralPath $tmp).Hash -ne $item.Hash){throw '업데이트 파일 검증 실패'}
   if($item.Name -eq 'MacroBrowser.ps1'){
    $tokens=$null;$errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile($tmp,[ref]$tokens,[ref]$errors)
    if($errors.Count){throw ('업데이트 스크립트 구문 오류: '+$errors[0].Message)}
   }
  }
  foreach($item in $files){
   $tmp=$item.Path+'.'+$stamp+'.update'
   $backup=$item.Path+'.'+$stamp+'.rollback'
   if([IO.File]::Exists($item.Path)){[IO.File]::Replace($tmp,$item.Path,$backup)}else{[IO.File]::Move($tmp,$item.Path)}
   $applied=@($item)+$applied
  }
  Start-Process -FilePath (Join-Path $folder 'MacroBrowser.exe') -WorkingDirectory $folder
  foreach($item in $applied){Remove-Item -LiteralPath ($item.Path+'.'+$stamp+'.rollback') -ErrorAction SilentlyContinue}
  $applied=@()
  $form.Close()
 }catch{
  $message=$_.Exception.Message
  foreach($item in $applied){
   $backup=$item.Path+'.'+$stamp+'.rollback'
   try{
    if([IO.File]::Exists($backup)){[IO.File]::Replace($backup,$item.Path,[NullString]::Value)}
    else{[IO.File]::Delete($item.Path)}
   }catch{$message+=[Environment]::NewLine+'복구 파일을 확인하세요: '+$backup}
  }
  $tooltips.SetToolTip($update,'업데이트 확인 실패')
  [void][Windows.Forms.MessageBox]::Show($message,'업데이트')
 }finally{
  foreach($item in $files){Remove-Item -LiteralPath ($item.Path+'.'+$stamp+'.update') -ErrorAction SilentlyContinue}
  $update.Enabled=$true
 }
}
$update.Add_Click({Check-Update})
$lockButton.Add_Click({Start-Process -FilePath (Join-Path $folder 'MacroBrowser.exe') -WorkingDirectory $folder;$form.Close()})

$homePath=Join-Path $root 'home.html'
$script:homeHtml=[IO.File]::ReadAllText($homePath)
try {
 [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
 $client=New-Object Net.WebClient;$client.Encoding=[Text.Encoding]::UTF8
 try {$xml=New-Object Xml.XmlDocument;$xml.XmlResolver=$null;$xml.LoadXml($client.DownloadString('https://www.yna.co.kr/rss/news.xml'))}finally{$client.Dispose()}
 $items=@($xml.SelectNodes('/rss/channel/item')|Select-Object -First 6)
 $list=foreach($item in $items){$url=$item.SelectSingleNode('link').InnerText;$name=$item.SelectSingleNode('title').InnerText;if($url -match '^https://([a-z0-9-]+\.)*yna\.co\.kr/'){ '<li><a href="'+[Security.SecurityElement]::Escape($url)+'">'+[Security.SecurityElement]::Escape($name)+'</a></li>' }}
 if($list){$script:homeHtml=$script:homeHtml.Replace('<!--HEADLINES-->',$list -join '')}
} catch {}
Render-Favorites;Render-Phrases
[Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($deps)
$form.WindowState='Maximized'
[void]$form.Handle
$ribbonLayout = @()
try { $ribbonLayout = Load-Json (Join-Path $root 'ribbon-layout.vault') $null } catch {}
Apply-RibbonSettings $ribbonLayout
$ribbon.Add_SizeChanged({ Position-RibbonGroups })
Initialize-BrowserTab $web
Set-ActiveWebView $web
$web.CoreWebView2.NavigateToString($script:homeHtml)
$form.Add_Shown({Start-PaletteHotkey;Check-Update})
$form.Add_FormClosed({
 if ($null -ne $script:paletteHotkey) { $script:paletteHotkey.Dispose() }
 $palette.Dispose()
 foreach ($page in @($tabs.Controls)) {
  if ($page.Tag) { try { $page.Tag.Dispose() } catch {} }
 }
 try { if (Test-Path $webProfilePath) { Remove-Item $webProfilePath -Recurse -Force -ErrorAction SilentlyContinue } } catch {}
})
[void]$form.ShowDialog()
