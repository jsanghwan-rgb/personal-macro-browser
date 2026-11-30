$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Join-Path $env:LOCALAPPDATA 'PersonalMacroBrowser'
$folder=Join-Path $root 'App'
$macroFile=Join-Path $root 'macros.json'
$phraseFile=Join-Path $root 'phrases.json'
$deps=Join-Path $folder 'WebView2'
Add-Type -Path (Join-Path $deps 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $deps 'Microsoft.Web.WebView2.WinForms.dll')
$macros=@();$phrases=@()
if(Test-Path $macroFile){$v=Get-Content $macroFile -Raw -Encoding UTF8|ConvertFrom-Json;if($null-ne$v){$macros=@($v)}}
if(Test-Path $phraseFile){$v=Get-Content $phraseFile -Raw -Encoding UTF8|ConvertFrom-Json;if($null-ne$v){$phrases=@($v)}}
[Windows.Forms.Application]::EnableVisualStyles()
function Save-Json($path,$value) {
 [IO.Directory]::CreateDirectory($root)|Out-Null
 $tmp=$path+'.'+[Guid]::NewGuid().ToString()+'.tmp'
 try {
  [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject @($value) -Depth 5),(New-Object Text.UTF8Encoding($false)))
  if([IO.File]::Exists($path)){[IO.File]::Replace($tmp,$path,$path+'.bak')}else{[IO.File]::Move($tmp,$path)}
 } finally {if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function New-Button($text,$parent,$x,$y,$w,$h,$bg='#E7F0EB',$fg='#17483B') {
 $b=New-Object Windows.Forms.Button;$b.Text=$text;$b.SetBounds($x,$y,$w,$h);$b.FlatStyle='Flat';$b.FlatAppearance.BorderSize=0;$b.BackColor=$bg;$b.ForeColor=$fg;$b.Cursor='Hand';$parent.Controls.Add($b);return $b
}
$form=New-Object Windows.Forms.Form
$form.Text='개인 매크로 브라우저'
$form.ClientSize=New-Object Drawing.Size(1440,900)
$form.MinimumSize=New-Object Drawing.Size(1000,650)
$form.StartPosition='CenterScreen'
$form.Font=New-Object Drawing.Font('Malgun Gothic',9)
$form.BackColor='#F0F5F1'
$top=New-Object Windows.Forms.Panel;$top.Dock='Top';$top.Height=54;$top.BackColor='#153E39';$form.Controls.Add($top)
$title=New-Object Windows.Forms.Label;$title.Text='매크로 브라우저';$title.ForeColor='White';$title.Font=New-Object Drawing.Font('Malgun Gothic',12,[Drawing.FontStyle]::Bold);$title.SetBounds(14,13,143,28);$top.Controls.Add($title)
$back=New-Button '‹' $top 160 9 36 34 '#28564F' 'White'
$forward=New-Button '›' $top 200 9 36 34 '#28564F' 'White'
$refresh=New-Button '↻' $top 240 9 36 34 '#28564F' 'White'
$homeButton=New-Button '홈' $top 280 9 45 34 '#28564F' 'White'
$address=New-Object Windows.Forms.TextBox;$address.SetBounds(335,11,850,31);$address.Anchor='Top,Left,Right';$address.Font=New-Object Drawing.Font('Malgun Gothic',10);$top.Controls.Add($address)
$go=New-Button '이동' $top 1194 9 70 34 '#A8E6C9' '#10382E';$go.Anchor='Top,Right'
$update=New-Button '업데이트' $top 1272 9 140 34 '#28564F' 'White';$update.Anchor='Top,Right'
$split=New-Object Windows.Forms.SplitContainer;$split.Dock='Fill';$split.Orientation='Vertical';$split.SplitterDistance=300;$split.BackColor='#F0F5F1';$form.Controls.Add($split);$split.SendToBack()
$split.Panel1.BackColor='#F0F5F1';$split.Panel2.BackColor='White'
$side=New-Object Windows.Forms.Panel;$side.Dock='Fill';$side.AutoScroll=$true;$split.Panel1.Controls.Add($side)
$heading=New-Object Windows.Forms.Label;$heading.Text='즐겨찾기';$heading.Font=New-Object Drawing.Font('Malgun Gothic',12,[Drawing.FontStyle]::Bold);$heading.SetBounds(14,13,150,28);$side.Controls.Add($heading)
$addMacro=New-Button '+ 추가' $side 210 10 76 30 '#186751' 'White';$addMacro.Anchor='Top,Right'
$favPanel=New-Object Windows.Forms.FlowLayoutPanel;$favPanel.SetBounds(10,48,280,215);$favPanel.Anchor='Top,Left,Right';$favPanel.FlowDirection='LeftToRight';$favPanel.WrapContents=$true;$favPanel.AutoScroll=$true;$side.Controls.Add($favPanel)
$line=New-Object Windows.Forms.Label;$line.BorderStyle='Fixed3D';$line.SetBounds(14,270,270,2);$line.Anchor='Top,Left,Right';$side.Controls.Add($line)
$phHeading=New-Object Windows.Forms.Label;$phHeading.Text='자동 입력 문구';$phHeading.Font=New-Object Drawing.Font('Malgun Gothic',12,[Drawing.FontStyle]::Bold);$phHeading.SetBounds(14,283,170,28);$side.Controls.Add($phHeading)
$addPhrase=New-Button '+ 추가' $side 210 280 76 30 '#186751' 'White';$addPhrase.Anchor='Top,Right'
$search=New-Object Windows.Forms.TextBox;$search.SetBounds(14,319,272,29);$search.Anchor='Top,Left,Right';$search.AccessibleName='문구 찾기';$side.Controls.Add($search)
$phrasePanel=New-Object Windows.Forms.FlowLayoutPanel;$phrasePanel.SetBounds(10,355,280,410);$phrasePanel.Anchor='Top,Bottom,Left,Right';$phrasePanel.FlowDirection='TopDown';$phrasePanel.WrapContents=$false;$phrasePanel.AutoScroll=$true;$side.Controls.Add($phrasePanel)
$hint=New-Object Windows.Forms.Label;$hint.Text='문구를 누르면 현재 웹 입력칸에 들어갑니다.\r\n우클릭하면 수정·삭제할 수 있습니다.';$hint.ForeColor='#557068';$hint.SetBounds(14,776,272,48);$hint.Anchor='Bottom,Left,Right';$side.Controls.Add($hint)
$web=New-Object Microsoft.Web.WebView2.WinForms.WebView2;$web.Dock='Fill';$split.Panel2.Controls.Add($web)
$profile=Join-Path $env:TEMP ('MacroBrowser-'+[Guid]::NewGuid().ToString('N'))
$script:homeHtml=''
function Convert-Url([string]$s){$s=$s.Trim();if($s -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://'){$s='https://'+$s};$u=$null;if(-not[Uri]::TryCreate($s,[UriKind]::Absolute,[ref]$u)-or$u.Scheme -notin @('https','http')){throw '웹 주소를 확인하세요.'};return $u.AbsoluteUri}
function Navigate($url){try{$web.CoreWebView2.Navigate((Convert-Url $url))}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'주소 확인')}}
function Edit-Macro([int]$i){
 $d=New-Object Windows.Forms.Form;$d.Text='즐겨찾기 등록';$d.StartPosition='CenterParent';$d.ClientSize=New-Object Drawing.Size(420,180);$d.Font=$form.Font
 $l=New-Object Windows.Forms.Label;$l.Text='이름';$l.SetBounds(15,15,370,22);$d.Controls.Add($l)
 $n=New-Object Windows.Forms.TextBox;$n.SetBounds(15,40,390,28);$d.Controls.Add($n)
 $l2=New-Object Windows.Forms.Label;$l2.Text='주소';$l2.SetBounds(15,75,370,22);$d.Controls.Add($l2)
 $u=New-Object Windows.Forms.TextBox;$u.SetBounds(15,100,390,28);$d.Controls.Add($u)
 if($i -ge 0){$n.Text=$macros[$i].Name;$u.Text=$macros[$i].Urls[0]}
 $ok=New-Button '저장' $d 310 140 95 30 '#186751' 'White';$cancel=New-Button '취소' $d 205 140 95 30;$ok.DialogResult='OK';$cancel.DialogResult='Cancel';$d.AcceptButton=$ok;$d.CancelButton=$cancel
 if($d.ShowDialog($form)-eq'OK'){try{$item=[pscustomobject]@{Name=$n.Text.Trim();Urls=@((Convert-Url $u.Text));Icon=$n.Text.Substring(0,1)};if(!$item.Name){throw '이름을 입력하세요.'};if($i -lt 0){$script:macros+=@($item)}else{$script:macros[$i]=$item};Save-Json $macroFile $macros;Render-Favorites}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message)}}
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
 if($d.ShowDialog($form)-eq'OK'){if(!$n.Text.Trim() -or !$v.Text){[void][Windows.Forms.MessageBox]::Show('이름과 내용을 입력하세요.')}else{$item=[pscustomobject]@{Name=$n.Text.Trim();Text=$v.Text};if($i -lt 0){$script:phrases+=@($item)}else{$script:phrases[$i]=$item};Save-Json $phraseFile $phrases;Render-Phrases}}
 $d.Dispose()
}
function Render-Favorites{
 $favPanel.Controls.Clear()
 for($i=0;$i -lt $macros.Count;$i++){
  $idx=$i;$m=$macros[$idx];$b=New-Button ($m.Icon+'  '+$m.Name) $favPanel 0 0 125 36 'White' '#23483E';$b.Margin=New-Object Windows.Forms.Padding(2);$b.TextAlign='MiddleLeft';$b.AutoEllipsis=$true;$b.Tag=$idx;$b.Add_Click({param($sender,$e);Navigate $script:macros[$sender.Tag].Urls[0]})
  $menu=New-Object Windows.Forms.ContextMenuStrip;$e=$menu.Items.Add('수정');$e.Tag=$idx;$e.Add_Click({param($sender,$e);Edit-Macro $sender.Tag});$r=$menu.Items.Add('삭제');$r.Tag=$idx;$r.Add_Click({param($sender,$e);$ix=$sender.Tag;$script:macros=@(for($j=0;$j -lt $macros.Count;$j++){if($j-ne$ix){$macros[$j]}});Save-Json $macroFile $macros;Render-Favorites});$b.ContextMenuStrip=$menu
 }
}
function Insert-Phrase($text){
 $json=ConvertTo-Json -Compress -InputObject ([string]$text)
 $js="(()=>{const t=$json,e=document.activeElement;if(e&&(e.isContentEditable||/^(INPUT|TEXTAREA)$/.test(e.tagName))){if(e.isContentEditable){document.execCommand('insertText',false,t)}else{const a=e.selectionStart??e.value.length,b=e.selectionEnd??e.value.length;e.setRangeText(t,a,b,'end')}e.dispatchEvent(new Event('input',{bubbles:true}));return}navigator.clipboard.writeText(t).catch(()=>{})})()"
 [void]$web.CoreWebView2.ExecuteScriptAsync($js)
}
function Render-Phrases{
 $phrasePanel.Controls.Clear();$q=$search.Text.Trim()
 for($i=0;$i -lt $phrases.Count;$i++){
  $idx=$i;$p=$phrases[$idx];if($q -and $p.Name.IndexOf($q,[StringComparison]::OrdinalIgnoreCase)-lt 0 -and $p.Text.IndexOf($q,[StringComparison]::OrdinalIgnoreCase)-lt 0){continue}
  $b=New-Button $p.Name $phrasePanel 0 0 252 34 'White' '#23483E';$b.TextAlign='MiddleLeft';$b.AutoEllipsis=$true;$b.Tag=$idx;$b.Add_Click({param($sender,$e);Insert-Phrase $script:phrases[$sender.Tag].Text})
  $menu=New-Object Windows.Forms.ContextMenuStrip;$e=$menu.Items.Add('수정');$e.Tag=$idx;$e.Add_Click({param($sender,$e);Edit-Phrase $sender.Tag});$r=$menu.Items.Add('삭제');$r.Tag=$idx;$r.Add_Click({param($sender,$e);$ix=$sender.Tag;$script:phrases=@(for($j=0;$j -lt $phrases.Count;$j++){if($j-ne$ix){$phrases[$j]}});Save-Json $phraseFile $phrases;Render-Phrases});$b.ContextMenuStrip=$menu
 }
}
$addMacro.Add_Click({Edit-Macro -1});$addPhrase.Add_Click({Edit-Phrase -1});$search.Add_TextChanged({Render-Phrases})
$web.add_NavigationCompleted({$address.Text=$web.Source.ToString()})
$web.add_CoreWebView2InitializationCompleted({
 if($web.CoreWebView2){$web.CoreWebView2.Settings.AreDefaultContextMenusEnabled=$true;$web.CoreWebView2.add_WebMessageReceived({param($sender,$args);$msg=$args.TryGetWebMessageAsString();if($msg -match '^https?://'){Navigate $msg}});$web.CoreWebView2.NavigateToString($script:homeHtml)}
})
$back.Add_Click({if($web.CoreWebView2 -and $web.CoreWebView2.CanGoBack){$web.CoreWebView2.GoBack()}})
$forward.Add_Click({if($web.CoreWebView2 -and $web.CoreWebView2.CanGoForward){$web.CoreWebView2.GoForward()}})
$refresh.Add_Click({if($web.CoreWebView2){$web.CoreWebView2.Reload()}})
$homeButton.Add_Click({if($web.CoreWebView2){$web.CoreWebView2.NavigateToString($script:homeHtml)}})
$go.Add_Click({Navigate $address.Text});$address.Add_KeyDown({if($_.KeyCode-eq'Enter'){Navigate $address.Text}})
$baseUrl='https://raw.githubusercontent.com/jsanghwan-rgb/personal-macro-browser/main'
$appPath=$PSCommandPath
function Check-Update {
 $update.Enabled=$false;$update.Text='확인 중…'
 try {
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  $m=Invoke-RestMethod "$baseUrl/update.json" -TimeoutSec 10
  if([version]$m.version -le [version]'2.1.0'){$update.Text='최신 버전';return}
  foreach($item in @(@('MacroBrowser.ps1',$m.appSha),@('home.html',$m.homeSha))){
   $dest=Join-Path $folder $item[0];$tmp=$dest+'.update'
   Invoke-WebRequest -UseBasicParsing "$baseUrl/$($item[0])" -OutFile $tmp -TimeoutSec 30
   if((Get-FileHash $tmp).Hash -ne $item[1]){throw '업데이트 파일 검증 실패'}
   if([IO.File]::Exists($dest)){[IO.File]::Replace($tmp,$dest,$dest+'.bak')}else{[IO.File]::Move($tmp,$dest)}
  }
  Start-Process (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -STA -ExecutionPolicy Bypass -File "'+$appPath+'"')
  $form.Close()
 }catch{$update.Text='업데이트 확인';[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'업데이트')}
 finally{$update.Enabled=$true}
}
$update.Add_Click({Check-Update})

$homePath=Join-Path $folder 'home.html'
$script:homeHtml=[IO.File]::ReadAllText($homePath)
try {
 [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
 $client=New-Object Net.WebClient;$client.Encoding=[Text.Encoding]::UTF8
 try {$xml=New-Object Xml.XmlDocument;$xml.XmlResolver=$null;$xml.LoadXml($client.DownloadString('https://www.yna.co.kr/rss/news.xml'))}finally{$client.Dispose()}
 $items=@($xml.SelectNodes('/rss/channel/item')|Select-Object -First 6)
 $list=foreach($item in $items){$url=$item.SelectSingleNode('link').InnerText;$name=$item.SelectSingleNode('title').InnerText;if($url -match '^https://([a-z0-9-]+\.)*yna\.co\.kr/'){ '<li><a href="'+[Security.SecurityElement]::Escape($url)+'">'+[Security.SecurityElement]::Escape($name)+'</a></li>' }}
 if($list){$script:homeHtml=$script:homeHtml.Replace('<li><a href="https://www.yna.co.kr/">연합뉴스에서 최신 기사 보기 ↗</a></li>',$list -join '')}
} catch {}
Render-Favorites;Render-Phrases
$options=New-Object Microsoft.Web.WebView2.Core.CoreWebView2EnvironmentOptions;$options.AdditionalBrowserArguments='--inprivate'
$task=[Microsoft.Web.WebView2.Core.CoreWebView2Environment]::CreateAsync($null,$profile,$options)
while(-not $task.IsCompleted){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 15}
$environment=$task.GetAwaiter().GetResult()
$init=$web.EnsureCoreWebView2Async($environment)
while(-not $init.IsCompleted){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 15}
$init.GetAwaiter().GetResult()
$form.Add_Shown({Check-Update})
$form.Add_FormClosed({try{$web.Dispose();if(Test-Path $profile){Remove-Item $profile -Recurse -Force -ErrorAction SilentlyContinue}}catch{}})
[void]$form.ShowDialog()
