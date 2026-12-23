# Claude pets: one small desktop pet per live Claude Code session (status files in .\sessions, written by hook.js).
# Left click a pet = bring its terminal to the front. Drag = move it. Right click = close all pets.
# Type "pet off" / "pet on" in a Claude terminal to hide / show that terminal's pet. The X under a pet = pet off.
$mutex = New-Object Threading.Mutex($false, 'ClaudePets')
if (!$mutex.WaitOne(0)) { exit }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -Namespace W -Name U -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
[DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
[DllImport("kernel32.dll")] public static extern bool SetProcessWorkingSetSize(IntPtr proc, IntPtr min, IntPtr max);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
public delegate bool Cb(IntPtr h, IntPtr l);
[DllImport("user32.dll")] static extern bool EnumWindows(Cb cb, IntPtr l);
[DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
[DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
// How loud the microphone is right now, 0 to 1 (-1 = could not read it). Only reads the level: nothing is recorded.
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator {}
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { int Skip(); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice dev); }
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioMeterInformation { [PreserveSig] int GetPeakValue(out float peak); }
static IAudioMeterInformation meter;
public static float MicLevel() {
    try {
        if (meter == null) {
            IMMDevice d; object o; Guid iid = typeof(IAudioMeterInformation).GUID;
            if (((IMMDeviceEnumerator)new MMDeviceEnumerator()).GetDefaultAudioEndpoint(1, 0, out d) != 0 || d.Activate(ref iid, 23, IntPtr.Zero, out o) != 0) return -1;
            meter = (IAudioMeterInformation)o;
        }
        float p; return meter.GetPeakValue(out p) == 0 ? p : -1;
    } catch { meter = null; return -1; }
}
// While on, clicking window h does not take the keyboard away from the app you were typing in.
public static void NoActivate(IntPtr h, bool on) {
    int s = GetWindowLong(h, -20);
    SetWindowLong(h, -20, on ? s | 0x08000000 : s & ~0x08000000);
}
// The real app window of the program that owns "any": its biggest visible window that is not a tool or overlay window.
// Needed because some apps (the ChatGPT app) also keep a see-through overlay window, and Windows may report that one first.
public static IntPtr Real(IntPtr any) {
    if (any == IntPtr.Zero) return any;
    uint pid; GetWindowThreadProcessId(any, out pid);
    IntPtr best = any; long area = 0;
    EnumWindows((h, l) => {
        uint p; GetWindowThreadProcessId(h, out p); RECT r;
        if (p == pid && IsWindowVisible(h) && (GetWindowLong(h, -20) & 0x80) == 0 && GetWindowRect(h, out r)) {
            long a = (long)(r.R - r.L) * (r.B - r.T);
            if (a > area) { area = a; best = h; }
        }
        return true;
    }, IntPtr.Zero);
    return best;
}
'@

$dir = Join-Path $PSScriptRoot 'sessions'
$rows = @{ idle = 0; working = 1; done = 2; waiting = 3 }   # sprite.png: 4 rows (these states) x 6 frames each
$cols = 6
$frames = $null
$spritePath = Join-Path $PSScriptRoot 'sprite.png'
if (Test-Path $spritePath) {
    $sheet = New-Object Windows.Media.Imaging.BitmapImage
    $sheet.BeginInit(); $sheet.CacheOption = 'OnLoad'; $sheet.UriSource = [Uri]$spritePath; $sheet.EndInit()
    $fw = [int][math]::Floor($sheet.PixelWidth / $cols); $fh = [int][math]::Floor($sheet.PixelHeight / 4)
    $frames = foreach ($r in 0..3) {
        , @(foreach ($c in 0..($cols - 1)) {
            New-Object Windows.Media.Imaging.CroppedBitmap($sheet, (New-Object Windows.Int32Rect(($c * $fw), ($r * $fh), $fw, $fh)))
        })
    }
}

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False" ShowActivated="False" SizeToContent="Height" Width="300" Cursor="Hand"
        FontFamily="Segoe UI">
  <StackPanel Margin="8">
    <StackPanel Name="Bub">
    <Border Background="#F51F1E1D" BorderBrush="#33FFFFFF" BorderThickness="1" CornerRadius="12" Padding="11,8">
      <Border.Effect><DropShadowEffect BlurRadius="10" ShadowDepth="2" Opacity="0.35"/></Border.Effect>
      <StackPanel>
        <StackPanel Orientation="Horizontal">
          <Ellipse Name="Dot" Width="8" Height="8" Margin="0,1,6,0"/>
          <TextBlock Name="Proj" Foreground="#E8926F" FontWeight="SemiBold" FontSize="13" MaxWidth="230" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
        <TextBlock Name="Txt" Foreground="#F2F0EB" FontSize="15" LineHeight="21" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="147" Margin="0,4,0,0"/>
      </StackPanel>
    </Border>
    <Path Data="M0,0 L16,0 L8,8 Z" Fill="#F51F1E1D" HorizontalAlignment="Right" Margin="0,-1,48,2"/>
    </StackPanel>
    <DockPanel>
    <!-- Little menu under the pet: type in its terminal, talk to its terminal, hide or show the bubble. -->
    <Border Name="Menu" Background="#F51F1E1D" BorderBrush="#33FFFFFF" BorderThickness="1" CornerRadius="17" Padding="3"
            DockPanel.Dock="Bottom" HorizontalAlignment="Right" Margin="0,5,10,0" TextElement.FontFamily="Segoe MDL2 Assets" TextElement.Foreground="White" TextElement.FontSize="14">
      <StackPanel Orientation="Horizontal">
        <Border Name="BtnType" Width="28" Height="28" CornerRadius="14" Background="Transparent" ToolTip="Write a message to this Claude">
          <TextBlock Text="&#xE70F;" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <Border Name="Mic" Width="28" Height="28" CornerRadius="14" Background="Transparent" ToolTip="Click and talk to this terminal. Click again, press Enter or stop talking to send">
          <TextBlock Text="&#xE720;" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <Border Name="BtnFold" Width="28" Height="28" CornerRadius="14" Background="Transparent" ToolTip="Hide or show the bubble">
          <TextBlock Name="FoldIcon" Text="&#xE70D;" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <Border Name="BtnOff" Width="28" Height="28" CornerRadius="14" Background="Transparent" ToolTip="Turn this pet off. Type: pet on (in its terminal) to bring it back">
          <TextBlock Text="&#xE711;" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
      </StackPanel>
    </Border>
    <Grid Name="Pet" Width="96" Height="96" HorizontalAlignment="Right" Margin="0,0,8,0">
      <!-- Pixel pet on a 16x16 grid, 6px per cell: body, two arms, four legs, two eyes, and a laptop shown while working. -->
      <Canvas Name="Blob" SnapsToDevicePixels="True" RenderOptions.EdgeMode="Aliased">
        <Canvas Name="Guy">
        <Rectangle Fill="#D97757" Canvas.Left="12" Canvas.Top="36" Width="72" Height="48"/>
        <Rectangle Name="ArmL" Fill="#D97757" Canvas.Left="0" Canvas.Top="66" Width="12" Height="12"/>
        <Rectangle Name="ArmR" Fill="#D97757" Canvas.Left="84" Canvas.Top="66" Width="12" Height="12"/>
        <Rectangle Name="Leg1" Fill="#D97757" Canvas.Left="18" Canvas.Top="84" Width="6" Height="12"/>
        <Rectangle Name="Leg2" Fill="#D97757" Canvas.Left="30" Canvas.Top="84" Width="6" Height="12"/>
        <Rectangle Name="Leg3" Fill="#D97757" Canvas.Left="60" Canvas.Top="84" Width="6" Height="12"/>
        <Rectangle Name="Leg4" Fill="#D97757" Canvas.Left="72" Canvas.Top="84" Width="6" Height="12"/>
        <Rectangle Name="EyeL" Fill="Black" Canvas.Left="24" Canvas.Top="48" Width="6" Height="18"/>
        <Rectangle Name="EyeR" Fill="Black" Canvas.Left="66" Canvas.Top="48" Width="6" Height="18"/>
        </Canvas>
        <!-- Laptop seen from the side: used when the pet turns sideways to type. -->
        <Canvas Name="LapSide" Visibility="Collapsed">
          <Rectangle Fill="#8E9299" Canvas.Left="66" Canvas.Top="78" Width="30" Height="6"/>
          <Rectangle Fill="#C9CCD1" Canvas.Left="90" Canvas.Top="54" Width="6" Height="24"/>
        </Canvas>
        <!-- Props: book = reading files, magnifier = searching, sweat = a command failed, confetti = big task done, z = asleep. -->
        <Canvas Name="Book" Visibility="Collapsed">
          <Rectangle Fill="#F4F1EA" Canvas.Left="27" Canvas.Top="66" Width="42" Height="21"/>
          <Rectangle Fill="#8E9299" Canvas.Left="46" Canvas.Top="66" Width="3" Height="21"/>
          <Rectangle Fill="#B9B4A8" Canvas.Left="31" Canvas.Top="72" Width="12" Height="2"/>
          <Rectangle Fill="#B9B4A8" Canvas.Left="31" Canvas.Top="78" Width="12" Height="2"/>
          <Rectangle Fill="#B9B4A8" Canvas.Left="53" Canvas.Top="72" Width="12" Height="2"/>
          <Rectangle Fill="#B9B4A8" Canvas.Left="53" Canvas.Top="78" Width="12" Height="2"/>
        </Canvas>
        <Canvas Name="Mag" Canvas.Top="56" Visibility="Collapsed">
          <Rectangle Fill="#4A4E55" Canvas.Left="20" Canvas.Top="20" Width="5" Height="14">
            <Rectangle.RenderTransform><RotateTransform Angle="-45"/></Rectangle.RenderTransform>
          </Rectangle>
          <Ellipse Stroke="#4A4E55" StrokeThickness="4" Fill="#88CFEAFF" Width="26" Height="26"/>
        </Canvas>
        <Rectangle Name="Sweat" Fill="#6EC6FF" Canvas.Left="82" Width="6" Height="9" Visibility="Collapsed"/>
        <TextBlock Name="Zz" Text="z" FontWeight="Bold" FontSize="18" Foreground="#6B7280" Canvas.Left="80" Visibility="Collapsed"/>
        <Canvas Name="Conf" Visibility="Collapsed">
          <Rectangle Fill="#F5C518" Width="5" Height="5"/><Rectangle Fill="#4CAF50" Width="5" Height="5"/>
          <Rectangle Fill="#3B82F6" Width="5" Height="5"/><Rectangle Fill="#E5383B" Width="5" Height="5"/>
          <Rectangle Fill="#A855F7" Width="5" Height="5"/><Rectangle Fill="#F5C518" Width="5" Height="5"/>
          <Rectangle Fill="#4CAF50" Width="5" Height="5"/><Rectangle Fill="#3B82F6" Width="5" Height="5"/>
        </Canvas>
        <Canvas Name="Lap" Visibility="Collapsed">
          <Rectangle Fill="#C9CCD1" Canvas.Left="30" Canvas.Top="66" Width="36" Height="24"/>
          <Rectangle Name="Glow" Fill="White" Canvas.Left="45" Canvas.Top="75" Width="6" Height="6"/>
          <Rectangle Fill="#8E9299" Canvas.Left="24" Canvas.Top="90" Width="48" Height="6"/>
        </Canvas>
      </Canvas>
      <Image Name="Img"/>
    </Grid>
    </DockPanel>
    <!-- Message box, opened by the pencil: type here and press Enter; the pet types it into its own terminal and sends it. -->
    <Border Name="Say" Visibility="Collapsed" Background="#F51F1E1D" BorderBrush="#33FFFFFF" BorderThickness="1" CornerRadius="14" Padding="10,5" Margin="0,5,0,0" Cursor="IBeam">
      <DockPanel>
        <!-- Who gets the message: this pet's own Claude, or straight to another pet's Claude (click to change). -->
        <Border Name="BtnTo" DockPanel.Dock="Left" CornerRadius="9" Background="#33FFFFFF" Padding="7,2" Margin="-4,0,6,0" Cursor="Hand" VerticalAlignment="Center" ToolTip="Who gets this message. Click to change">
          <TextBlock Name="ToTxt" Text="To: this Claude" Foreground="#F2F0EB" FontSize="11" MaxWidth="100" TextTrimming="CharacterEllipsis"/>
        </Border>
        <!-- Send button: the same as pressing Enter. -->
        <Border Name="BtnSend" DockPanel.Dock="Right" Width="24" Height="24" CornerRadius="12" Background="#D97757" Margin="6,0,-5,0" Cursor="Hand" ToolTip="Send (Enter)">
          <TextBlock Text="&#xE724;" FontFamily="Segoe MDL2 Assets" Foreground="White" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <Grid>
          <TextBlock Name="Hint" Text="Message" Foreground="#8A8A8A" FontSize="13" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <TextBox Name="Box" Background="Transparent" BorderThickness="0" Foreground="#F2F0EB" CaretBrush="#F2F0EB" FontSize="13" MaxLength="2000" VerticalAlignment="Center"/>
        </Grid>
      </DockPanel>
    </Border>
  </StackPanel>
</Window>
'@

# Paper plane: flies from one pet to another when its Claude sends a message to that Claude session.
$rocketXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False" ShowActivated="False" Width="44" Height="44" IsHitTestVisible="False">
  <Canvas Name="Plane" Width="44" Height="44" RenderTransformOrigin="0.5,0.5">
    <Path Fill="#F4F1EA" Stroke="#8E9299" StrokeThickness="1" Data="M2,20 L42,6 L30,38 L22,26 Z"/>
    <Path Fill="#C9CCD1" Data="M22,26 L42,6 L24,34 Z"/>
  </Canvas>
</Window>
'@
$script:rockets = New-Object Collections.ArrayList
$script:note = @{}    # pet window -> @{ text; until; hop }: a short line shown in the bubble instead of the status
$script:seen = @{}    # session id -> id of the last message whose plane was launched
$script:acked = @{}   # session id -> id of the last message whose result was shown

function Send-Rocket($from, $to, $name, $text) {
    $r = [Windows.Markup.XamlReader]::Parse($rocketXaml)
    $at = { param($win) $win.Top + $win.FindName('Pet').TranslatePoint((New-Object Windows.Point(0, 0)), $win).Y - 24 }
    $x0 = $from.Left + 214; $y0 = & $at $from
    # No pet for that session (pet off, or not a session on this laptop): the plane flies up and off the screen.
    if ($to) { $x1 = $to.Left + 214; $y1 = & $at $to } else { $x1 = $x0; $y1 = -60 }
    $r.Left = $x0; $r.Top = $y0
    $dur = [TimeSpan]::FromSeconds(1.4)
    $A = 'Windows.Media.Animation'
    $ay = New-Object "$A.DoubleAnimationUsingKeyFrames"; $ay.Duration = $dur
    $up = New-Object "$A.QuadraticEase"; $up.EasingMode = 'EaseOut'
    $down = New-Object "$A.QuadraticEase"; $down.EasingMode = 'EaseIn'
    [void]$ay.KeyFrames.Add((New-Object "$A.EasingDoubleKeyFrame"(([math]::Min($y0, $y1) - 110), ([Windows.Media.Animation.KeyTime]::FromPercent(0.5)), $up)))
    [void]$ay.KeyFrames.Add((New-Object "$A.EasingDoubleKeyFrame"($y1, ([Windows.Media.Animation.KeyTime]::FromPercent(1)), $down)))
    # Nose up on the way up, down on the way down; mirrored when it flies to the left.
    $rot = New-Object Windows.Media.RotateTransform(-25)
    $tg = New-Object Windows.Media.TransformGroup
    $tg.Children.Add($rot); $tg.Children.Add((New-Object Windows.Media.ScaleTransform($(if ($x1 -lt $x0) { -1 } else { 1 }), 1)))
    $r.FindName('Plane').RenderTransform = $tg
    $r.Tag = @{ from = $from; to = $to; name = $name; text = $text; at = (Get-Date).Add($dur) }
    $r.Show()
    $r.BeginAnimation([Windows.Window]::LeftProperty, (New-Object "$A.DoubleAnimation"($x0, $x1, $dur)))
    $r.BeginAnimation([Windows.Window]::TopProperty, $ay)
    $rot.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, (New-Object "$A.DoubleAnimation"(-25, 55, $dur)))
    [void]$script:rockets.Add($r)
}

$script:pets = @{}
$script:moved = @{}
$script:fx = @{}
$script:say = @{}
$script:drag = $null; $script:lastX = 0; $script:face = 1
$script:tick = 0
$script:pose = @{}   # pet window -> the pose it was last drawn in

# Voice: click a pet's mic and speak. The pet holds Space down in that terminal for you, exactly like holding the
# spacebar there (Claude Code's own voice input, which needs internet). It stops and presses Enter when you click the
# mic again, press Enter, or stop talking for a moment.
# shortcut: keys go wherever the cursor is inside the terminal's window; one window with many terminals = the active one gets them.
$script:voice = $null   # @{ win; text; on; until; sendAt; start; heard } while a pet is listening or showing a note
# shortcut: one loudness line for every microphone, and only once speech was heard; a noisy room never switches off
# by itself (click or Enter still does). Measure the room's own quiet level if that becomes a problem.
$loud = 0.04            # microphone level that counts as speech
$quietFor = 2.5         # seconds without speech, after some speech, that switch the mic off
$sendDelay = 2.5        # seconds between letting go and Enter, so Claude has time to write out what it heard
$holdTimer = New-Object Windows.Threading.DispatcherTimer   # repeats Space the way a held key does
$holdTimer.Interval = [TimeSpan]::FromMilliseconds(30)
$holdTimer.Add_Tick({
    $v = $script:voice
    if ([W.U]::MicLevel() -gt $loud) { $v.heard = Get-Date }
    # Stop when: you press Enter, you went quiet after speaking, 60 s passed, or the terminal lost the front.
    $front = [W.U]::GetForegroundWindow() -eq [IntPtr][int64]$v.win.Tag.hwnd
    $quiet = $v.heard -and ((Get-Date) - $v.heard).TotalSeconds -gt $quietFor
    if (!$front -or $quiet -or [W.U]::GetAsyncKeyState(0x0D) -lt 0 -or ((Get-Date) - $v.start).TotalSeconds -gt 60) { Stop-Voice; return }
    [W.U]::keybd_event(0x20, 0, 0, [UIntPtr]::Zero)
})

function Show-Terminal($win) {
    $h = [IntPtr][int64]$win.Tag.hwnd
    if ([W.U]::GetForegroundWindow() -eq $h) { return }   # already in front: leave the keyboard where it is
    if ($h -ne [IntPtr]::Zero) { if ([W.U]::IsIconic($h)) { [void][W.U]::ShowWindow($h, 9) }; [void][W.U]::SetForegroundWindow($h) }
}

function Start-Voice($win) {
    if ($script:voice -and $script:voice.on) { Stop-Voice; return }   # second click on a mic = off
    $script:voice = @{ win = $win; text = 'Listening... stop talking, press Enter or click the mic to send.'; on = $true; until = $null; sendAt = $null; start = Get-Date; heard = $null }
    Show-Terminal $win; Start-Sleep -Milliseconds 200
    # Never press keys blind: only when the pet's terminal is the window in front.
    if ([W.U]::GetForegroundWindow() -ne [IntPtr][int64]$win.Tag.hwnd) {
        $script:voice.on = $false; $script:voice.until = (Get-Date).AddSeconds(5); $script:voice.text = 'I could not bring the terminal to the front.'
        return
    }
    $holdTimer.Start()
}

function Stop-Voice {
    $holdTimer.Stop()
    [W.U]::keybd_event(0x20, 0, 2, [UIntPtr]::Zero)   # let go of Space
    $v = $script:voice
    $v.on = $false
    # Off again within a moment is a double click, not speech: press nothing, so it never sends your half-typed prompt.
    if (((Get-Date) - $v.start).TotalSeconds -lt 0.8) { $v.text = 'Mic off. Click the mic once, then speak.'; $v.until = (Get-Date).AddSeconds(4); return }
    $v.text = 'Sending...'
    $v.sendAt = (Get-Date).AddSeconds($sendDelay); $v.until = $v.sendAt.AddSeconds(3)
}

# Called from the main tick once the wait after letting go is over.
function Send-Enter {
    $v = $script:voice
    $v.sendAt = $null
    if ([W.U]::GetForegroundWindow() -ne [IntPtr][int64]$v.win.Tag.hwnd) { $v.text = 'The terminal is not in front, so I did not press Enter.'; return }
    [W.U]::keybd_event(0x0D, 0, 0, [UIntPtr]::Zero); [W.U]::keybd_event(0x0D, 0, 2, [UIntPtr]::Zero)
    $v.text = 'Sent.'
}

# Message box under a pet: the text is put in that session's own inbox file, and the session's waiter (hook.js wait)
# hands it to Claude. No keys are pressed and no window is touched, so it always reaches the right terminal.
# Opens or closes a pet's message box; the pencil stays lit while the box is open.
function Set-Box($win, $open) {
    $win.FindName('Say').Visibility = if ($open) { 'Visible' } else { 'Collapsed' }
    $win.FindName('BtnType').Background = if ($open) { '#D97757' } else { 'Transparent' }
}
$script:sent = @{}     # pet window -> @{ file; at; tid; who }: a message not yet picked up by its session
$script:target = @{}   # pet window -> session id its box sends to; nothing = the pet's own Claude
function Get-PetId($win) { $script:pets.Keys | Where-Object { $script:pets[$_] -eq $win } | Select-Object -First 1 }
function Show-Target($win) {
    $t = $script:pets[[string]$script:target[$win]]
    $win.FindName('ToTxt').Text = if ($t) { "To: $($t.Tag.name)" } else { 'To: this Claude' }
}
# A message can go straight to another pet's Claude: no Claude in between has to read it and pass it on,
# so it arrives at once and costs no tokens on the way. The plane flies from this pet to that one.
function Send-Text($win, $box) {
    $text = ($box.Text -replace '\s+', ' ').Trim()
    if (!$text) { return }
    $id = Get-PetId $win
    $tid = $script:target[$win]
    if ($tid -and !$script:pets[$tid]) {   # that pet was closed meanwhile: back to this Claude, text stays in the box
        $script:target.Remove($win); Show-Target $win
        $script:note[$win] = @{ text = 'That pet is gone. Your text is still in the box.'; until = (Get-Date).AddSeconds(6) }; return
    }
    if (!$tid) { $tid = $id }
    $file = Join-Path $dir "$tid.inbox"
    try { [IO.File]::AppendAllText($file, "$text`n") }   # the text stays in the box if it could not be saved
    catch { $script:note[$win] = @{ text = 'I could not send that. Your text is still in the box.'; until = (Get-Date).AddSeconds(6) }; return }
    $box.Text = ''
    $who = if ($tid -eq $id) { 'this Claude' } else { [string]$script:pets[$tid].Tag.name }
    $script:sent[$win] = @{ file = $file; at = Get-Date; tid = $tid; who = $who }
    if ($tid -ne $id) { Send-Rocket $win $script:pets[$tid] 'you' $text }
    $script:note[$win] = @{ text = "Sending to $who..."; until = (Get-Date).AddSeconds(8) }
}

# Sync runs every second, so it stays cheap: a status file is parsed again only when it has changed, and the slow
# facts (is the session alive, its name, its real window) are looked up every 5 seconds, not every second.
$script:cache = @{}   # session id -> @{ stamp; s; i }
$script:slow = @{}    # session id -> @{ pid; at; dead; hwnd; name }
function Sync-Pets {
    $live = @{}
    $files = if ([IO.Directory]::Exists($dir)) { [IO.Directory]::GetFiles($dir, '*.json') } else { @() }
    foreach ($f in $files) {
        $id = [IO.Path]::GetFileNameWithoutExtension($f)
        $stamp = [IO.File]::GetLastWriteTimeUtc($f)
        $c = $script:cache[$id]
        if (!$c -or $c.stamp -ne $stamp) {
            try { $c = @{ stamp = $stamp; s = [IO.File]::ReadAllText($f) | ConvertFrom-Json } } catch { continue }   # half-written file: next pass
            $script:cache[$id] = $c
        }
        $s = $c.s
        $i = $script:slow[$id]
        if (!$i -or $i.pid -ne $s.pid -or ((Get-Date) - $i.at).TotalSeconds -ge 5) {
            # The pet's name = the session's name in Claude Code (/rename changes it); the folder name until it has one.
            $name = try { ([IO.File]::ReadAllText((Join-Path $env:USERPROFILE ".claude\sessions\$($s.pid).json")) | ConvertFrom-Json).name } catch {}
            if (!$name) { $name = Split-Path $s.cwd -Leaf }
            $i = @{ pid = $s.pid; at = Get-Date; name = [string]$name
                dead = if ($s.pid) { !(Get-Process -Id $s.pid -ErrorAction SilentlyContinue) } else { $stamp -lt [DateTime]::UtcNow.AddHours(-12) }
                hwnd = if ($s.hwnd) { [int64][W.U]::Real([IntPtr][int64]$s.hwnd) } else { 0 } }   # the window to bring forward
            $script:slow[$id] = $i
        }
        $offFile = [IO.Path]::ChangeExtension($f, '.off')   # "pet off" typed in that terminal, or its X clicked
        if ($i.dead) { Remove-Item $f, $offFile, ([IO.Path]::ChangeExtension($f, '.wait')), ([IO.Path]::ChangeExtension($f, '.inbox')) -ErrorAction SilentlyContinue; $script:cache.Remove($id); $script:slow.Remove($id); continue }
        if (![object]::ReferenceEquals($c.i, $i)) { $s | Add-Member name $i.name -Force; $s | Add-Member hwnd $i.hwnd -Force; $c.i = $i }
        if (![IO.File]::Exists($offFile)) { $live[$id] = $s }
    }
    foreach ($id in @($script:pets.Keys)) { if (!$live.ContainsKey($id)) { $script:pets[$id].Close(); $script:pets.Remove($id) } }
    $n = 0
    foreach ($id in ($live.Keys | Sort-Object)) {
        $s = $live[$id]
        $w = $script:pets[$id]
        if (!$w) {
            $w = [Windows.Markup.XamlReader]::Parse($xaml)
            if ($frames) { $w.FindName('Blob').Visibility = 'Collapsed' }
            $w.Add_MouseLeftButtonDown({ param($win)
                $x = $win.Left; $y = $win.Top
                # While you drag it the pet walks: faster tick for the legs, back to the slow tick after.
                $script:drag = $win; $script:lastX = $x; $timer.Interval = [TimeSpan]::FromMilliseconds(110)
                $win.DragMove()   # returns when the mouse is released
                $script:drag = $null; $timer.Interval = [TimeSpan]::FromMilliseconds(250)
                if ($win.Left -ne $x -or $win.Top -ne $y) { $script:moved[$win] = $true; return }   # dragged: stays where you put it
                Show-Terminal $win
            })
            # While the mouse is over the menu, clicks do not steal the keyboard from the terminal you were typing in,
            # so the mic's Space and Enter land exactly where your cursor already was.
            $w.FindName('Menu').Add_MouseEnter({ param($s) [W.U]::NoActivate((New-Object Windows.Interop.WindowInteropHelper ([Windows.Window]::GetWindow($s))).Handle, $true) })
            $w.FindName('Menu').Add_MouseLeave({ param($s) [W.U]::NoActivate((New-Object Windows.Interop.WindowInteropHelper ([Windows.Window]::GetWindow($s))).Handle, $false) })
            # Menu buttons. Handled = true so a button click does not also start a drag or a click on the pet.
            # Pencil: open or close the message box, with the cursor already in it.
            $w.FindName('BtnType').Add_MouseLeftButtonDown({ param($s, $e)
                $e.Handled = $true
                $win = [Windows.Window]::GetWindow($s)
                $open = $win.FindName('Say').Visibility -ne 'Visible'
                Set-Box $win $open
                if (!$open) { return }
                # The menu normally leaves the keyboard with the terminal; here the pet's own box needs it.
                [W.U]::NoActivate((New-Object Windows.Interop.WindowInteropHelper $win).Handle, $false)
                [void]$win.Activate(); [void]$win.FindName('Box').Focus()
            })
            # "To" chip: each click moves to the next pet, then back to this pet's own Claude.
            $w.FindName('BtnTo').Add_MouseLeftButtonDown({ param($s, $e)
                $e.Handled = $true
                $win = [Windows.Window]::GetWindow($s); $me = Get-PetId $win
                $ids = @($null) + @($script:pets.Keys | Sort-Object | Where-Object { $_ -ne $me })
                $script:target[$win] = $ids[([array]::IndexOf($ids, $script:target[$win]) + 1) % $ids.Count]
                Show-Target $win; [void]$win.FindName('Box').Focus()
            })
            $w.FindName('BtnSend').Add_MouseLeftButtonDown({ param($s, $e)
                $e.Handled = $true
                $win = [Windows.Window]::GetWindow($s); Send-Text $win $win.FindName('Box'); [void]$win.FindName('Box').Focus()
            })
            $w.FindName('Mic').Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Start-Voice ([Windows.Window]::GetWindow($s)) })
            $w.FindName('BtnFold').Add_MouseLeftButtonDown({ param($s, $e)
                $e.Handled = $true
                $win = [Windows.Window]::GetWindow($s); $bub = $win.FindName('Bub')
                $hide = $bub.Visibility -eq 'Visible'
                $bub.Visibility = if ($hide) { 'Collapsed' } else { 'Visible' }
                $win.FindName('FoldIcon').Text = if ($hide) { [string][char]0xE70E } else { [string][char]0xE70D }   # arrow up = show again
            })
            # X button = the same as typing "pet off" in that terminal: leave an .off marker; the next sync removes the pet.
            $w.FindName('BtnOff').Add_MouseLeftButtonDown({ param($s, $e)
                $e.Handled = $true
                $win = [Windows.Window]::GetWindow($s)
                $id = $script:pets.Keys | Where-Object { $script:pets[$_] -eq $win } | Select-Object -First 1
                if ($id) { [void](New-Item -ItemType File -Force (Join-Path $dir "$id.off")) }
            })
            # Message box. Sent on key UP, so your finger is off Enter before the terminal gets the keyboard.
            $w.FindName('Box').Add_TextChanged({ param($s) [Windows.Window]::GetWindow($s).FindName('Hint').Visibility = if ($s.Text) { 'Collapsed' } else { 'Visible' } })
            $w.FindName('Box').Add_KeyUp({ param($s, $e)
                if ($e.Key -eq 'Return') { $e.Handled = $true; Send-Text ([Windows.Window]::GetWindow($s)) $s }
                elseif ($e.Key -eq 'Escape') { Set-Box ([Windows.Window]::GetWindow($s)) $false }
            })
            # Bubble grows upward: keep the pet's feet where they are when the text gets longer or shorter.
            $w.Add_SizeChanged({ param($win, $e)
                if ($e.PreviousSize.Height -gt 0) { $win.Top -= $e.NewSize.Height - $e.PreviousSize.Height }
            })
            $w.Add_MouseRightButtonUp({ [Windows.Application]::Current.Shutdown() })
            $script:pets[$id] = $w
            $w.Show()
        }
        $w.Tag = $s
        $w.FindName('Proj').Text = $s.name
        # A message typed in this pet's box: the inbox file disappears the moment the session's waiter takes it.
        $p = $script:sent[$w]
        if ($p -and !($script:rockets | Where-Object { $_.Tag.from -eq $w })) {   # while its plane is in the air, wait
            $msg = if (!(Test-Path $p.file)) { "$([char]0x2713) Delivered to $($p.who)" }
                elseif (((Get-Date) - $p.at).TotalSeconds -gt 6) {
                    # A session opened before the message box existed has no waiter until it finishes its next reply.
                    $wp = try { [int][IO.File]::ReadAllText([IO.Path]::ChangeExtension($p.file, '.wait')) } catch { 0 }
                    $t = $script:pets[[string]$p.tid]
                    if (!($t -and $t.Tag.state -eq 'working') -and !($wp -and (Get-Process -Id $wp -ErrorAction SilentlyContinue))) { "Saved, but $($p.who) is not listening yet. Type anything once in its terminal; after that it works every time." }
                    else { "Saved. $($p.who) will get it as soon as it finishes what it is doing." }
                }
            if ($msg) { $script:sent.Remove($w); $script:note[$w] = @{ text = $msg; until = (Get-Date).AddSeconds(7) } }
        }
        # A message this Claude sent to another Claude session: throw the plane once, then show the result once.
        $m = $s.mail
        if ($m) {
            $age = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [int64]$m.id   # old ones are not replayed after a restart
            $toName = ([string]$m.to) -replace ' \[\w+\]$'
            if ($script:seen[$id] -ne $m.id) {
                $script:seen[$id] = $m.id
                if ($age -lt 15000) {
                    $target = $script:pets.Values | Where-Object { $_ -ne $w -and $_.Tag.name -eq $toName } | Select-Object -First 1
                    Send-Rocket $w $target $s.name ([string]$m.text)
                    $script:note[$w] = @{ text = "Sending to $toName..."; until = (Get-Date).AddSeconds(8) }
                }
            }
            $flying = $script:rockets | Where-Object { $_.Tag.from -eq $w }
            if ($null -ne $m.ok -and !$flying -and $script:acked[$id] -ne $m.id) {
                $script:acked[$id] = $m.id
                if ($age -lt 60000) {
                    $script:note[$w] = @{ text = $(if ($m.ok) { "$([char]0x2713) Delivered to $toName" } else { "Could not deliver to $toName" }); until = (Get-Date).AddSeconds(6) }
                }
            }
        }
        $dot = @{ working = '#E8926F'; done = '#4CAF50'; waiting = '#E5383B'; error = '#F5C518' }[[string]$s.state]
        if (!$dot) { $dot = '#8A8A8A' }
        $d = $w.FindName('Dot'); if ($d.Tag -ne $dot) { $d.Fill = $dot; $d.Tag = $dot }
        $w.UpdateLayout()
        $n++
        if ($script:moved[$w]) { continue }
        $area = [Windows.SystemParameters]::WorkArea
        $w.Left = $area.Right - 305 * $n
        $w.Top = $area.Bottom - $w.ActualHeight
    }
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)   # slow tick on purpose: keeps CPU near zero
$timer.Add_Tick({
    # Sync once a second: every 4th tick normally, every tick when the timer has dropped to its 1-second rest pace.
    if ($timer.Interval.TotalMilliseconds -ge 1000 -or $script:tick % 4 -eq 0) { Sync-Pets }
    $rest = !$script:rockets.Count -and !$script:voice   # stays true only if every pet is asleep and nothing is moving
    if ($script:voice -and $script:voice.sendAt -and (Get-Date) -ge $script:voice.sendAt) { Send-Enter }
    $script:tick++
    # A plane that has landed: remove it, and the pet that caught it shows the message and hops.
    foreach ($r in @($script:rockets)) {
        if ((Get-Date) -lt $r.Tag.at) { continue }
        $r.Close(); $script:rockets.Remove($r)
        if ($r.Tag.to) { $script:note[$r.Tag.to] = @{ text = "From $($r.Tag.name): $($r.Tag.text)"; until = (Get-Date).AddSeconds(10); hop = $true } }
    }
    foreach ($w in $script:pets.Values) {
        $state = $w.Tag.state
        if ($frames) { $w.FindName('Img').Source = $frames[[int]$rows[[string]$state]][$script:tick % $cols] }   # unknown state: idle row
        $bob = if ($state -eq 'waiting' -and $script:tick % 4 -lt 2) { 6 } else { 0 }
        # A finished reply is typed out a few letters per tick, like the pet is talking; other text shows at once.
        $txt = [string]$w.Tag.text
        # Voice: while this pet listens (and a few seconds after) the bubble shows what it hears; the mic is red while listening.
        if ($script:voice -and $script:voice.until -and (Get-Date) -gt $script:voice.until) { $script:voice = $null }
        $mine = $script:voice -and $script:voice.win -eq $w
        $note = $script:note[$w]
        if ($note -and (Get-Date) -gt $note.until) { $script:note.Remove($w); $note = $null }
        $over = $mine -or $note   # a note or the voice text replaces the status, and shows at once
        if ($note) { $txt = [string]$note.text }
        if ($script:voice -and $script:voice.win -eq $w) { $txt = [string]$script:voice.text }
        $mic = $w.FindName('Mic'); $bg = if ($mine -and $script:voice.on) { '#E5383B' } else { 'Transparent' }
        if ($mic.Tag -ne $bg) { $mic.Background = $bg; $mic.Tag = $bg }   # set only on change: a new brush means a redraw
        $say = $script:say[$w]
        if (!$say -or $say.text -ne $txt) { $say = @{ text = $txt; n = $(if (!$over -and $state -in 'done', 'waiting') { 0 } else { $txt.Length }); since = Get-Date }; $script:say[$w] = $say }
        $asleep = $state -in 'idle', 'done' -and ((Get-Date) - $say.since).TotalMinutes -ge 5   # nothing new for 5 minutes
        if (!$asleep) { $rest = $false }
        $talking = $say.n -lt $txt.Length
        if ($talking) { $say.n = [math]::Min($txt.Length, $say.n + 7) }
        $w.FindName('Txt').Text = $txt.Substring(0, $say.n)
        # working: laptop out, eyes down, hands tap in turn. done: both hands up. waiting: right hand waves.
        $alt = [math]::Floor($script:tick / 2) % 2   # hands and legs move twice a second: half the redraws of every tick
        $armL = 66; $armR = 66; $eye = 48; $eyeX = 0; $wink = $false; $flip = 1; $side = $false; $shake = 0; $prop = ''
        switch ($state) {
            'working' {
                $tool = [string]$w.Tag.tool
                $prop = if ($tool -eq 'Read') { 'book' } elseif ($tool -match '^(Grep|Glob|WebSearch|WebFetch|ToolSearch)$') { 'mag' } else { '' }
                if ($prop) {
                    # Reading or searching: hands hold still, eyes scan left and right.
                    $armL = 63; $armR = 63; $eye = if ($prop -eq 'book') { 54 } else { 48 }
                    $eyeX = if ($script:tick % 8 -lt 4) { -6 } else { 6 }
                    break
                }
                $armL = 66 - 6 * $alt; $armR = 60 + 6 * $alt; $eye = 54
                # Work pose changes every ~7 seconds: front, sideways right, front, sideways left, thinking.
                switch (('front', 'side', 'front', 'sideL', 'think')[[math]::Floor($script:tick / 28) % 5]) {
                    'side'  { $side = $true }
                    'sideL' { $side = $true; $flip = -1 }
                    'think' { $armL = 66; $armR = 54; $eye = 45; $eyeX = if ($script:tick % 8 -lt 4) { -6 } else { 6 } }
                }
            }
            'error'   { $armL = 48; $armR = 48; $shake = 6 * $alt - 3 }   # hands on head, body shakes
            'done'    { if (!$asleep) { $armL = 54; $armR = 54 } }
            'waiting' { $armR = 60 - 12 * $alt }
        }
        # Fun moves: when not busy, every ~7 seconds each pet plays one random move for 6 ticks.
        $fx = $script:fx[$w]
        if (!$fx -or $script:tick - $fx.t -ge 28) { $fx = @{ n = Get-Random 'jump', 'wink', 'dance', 'look', 'spin'; t = $script:tick }; $script:fx[$w] = $fx }
        $k = $script:tick - $fx.t
        $party = $talking -and $w.Tag.party   # a big task just finished
        if ($party) { $bob = 8 * $alt; $armL = 48; $armR = 48 }
        elseif ($talking) { $bob = 3 * $alt; $armR = 54 + 6 * $alt }   # little bounce and hand wave while it talks
        elseif ($k -lt 6 -and !$asleep -and $state -in 'idle', 'done') {
            switch ($fx.n) {
                'jump'  { $bob = (0, 10, 16, 16, 10, 0)[$k]; $armL = 54; $armR = 54 }
                'wink'  { $wink = $k -in 1..3; $armR = 54 }
                'dance' { $armL = 66 - 12 * $alt; $armR = 54 + 12 * $alt; $bob = 4 * $alt }
                'look'  { $eyeX = if ($k -lt 3) { -6 } else { 6 } }
                'spin'  { $flip = (1, 0.5, -1, -1, 0.5, 1)[$k]; $bob = 4 }
            }
        }
        if ($note -and $note.hop) { $bob = 10 * $alt; $armL = 48; $armR = 48 }   # caught a message: hands up, hopping
        # Being dragged: turn to face the way it is moving, legs step in turn, arm swings, body bounces.
        $walk = $script:drag -eq $w
        if ($walk) {
            $dx = $w.Left - $script:lastX; $script:lastX = $w.Left
            if ($dx) { $script:face = [math]::Sign($dx) }
            $side = $true; $flip = $script:face; $bob = 4 * $alt; $armR = 60 + 6 * $alt; $eye = 48; $eyeX = 0
        }
        # Redrawing a see-through window is the expensive part, so the pet is only touched when its pose really changed:
        # a resting pet costs nothing between blinks.
        $blink = $asleep -or $script:tick % 16 -eq 0
        $key = "$state $armL $armR $eye $eyeX $wink $flip $side $shake $prop $bob $blink $party $walk " +
            $(if ($prop -eq 'mag' -or $party -or $asleep -or $state -eq 'error') { $script:tick }) + ' ' + $(if ($walk -or $state -in 'working', 'error') { $alt })
        if ($script:pose[$w] -eq $key) { continue }
        $script:pose[$w] = $key
        $move = New-Object Windows.Media.TransformGroup
        $move.Children.Add((New-Object Windows.Media.ScaleTransform($flip, 1, 48, 48)))
        $move.Children.Add((New-Object Windows.Media.TranslateTransform($shake, - $bob)))
        $w.FindName('Pet').RenderTransform = $move
        if ($frames) { continue }
        # Red body = this terminal needs your answer.
        $fill = if ($state -eq 'waiting') { '#E5383B' } else { '#D97757' }
        foreach ($r in $w.FindName('Guy').Children) { if ($r.Name -notlike 'Eye*') { $r.Fill = $fill } }
        $set = [Windows.Controls.Canvas]
        $show = { param($name, $on) $el = $w.FindName($name); $el.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }; $el }
        [void](& $show 'Book' ($prop -eq 'book'))
        $set::SetLeft((& $show 'Mag' ($prop -eq 'mag')), 20 + 8 * [math]::Abs($script:tick % 6 - 3))   # sweeps left and right
        $set::SetTop((& $show 'Sweat' ($state -eq 'error')), 30 + 6 * ($script:tick % 4))             # drop runs down
        $set::SetTop((& $show 'Zz' $asleep), 28 - 5 * ($script:tick % 4))                              # z floats up
        foreach ($c in (& $show 'Conf' $party).Children) { $set::SetLeft($c, (Get-Random -Maximum 92)); $set::SetTop($c, (Get-Random -Minimum -24 -Maximum 50)) }
        $set::SetTop($w.FindName('ArmL'), $armL); $set::SetTop($w.FindName('ArmR'), $armR)
        # Sideways: body slides back to make room, far arm and far eye hide, near eye moves to the front edge.
        $set::SetLeft($w.FindName('Guy'), $(if ($side) { -12 } else { 0 }))
        $w.FindName('ArmL').Opacity = [int]!$side
        $w.FindName('EyeL').Opacity = [int]!$side
        foreach ($p in @('EyeL', 24, $blink), @('EyeR', $(if ($side) { 72 } else { 66 }), ($blink -or $wink))) {
            $e = $w.FindName($p[0])
            $e.Height = if ($p[2]) { 3 } else { 18 }
            $set::SetLeft($e, $p[1] + $eyeX)
            $set::SetTop($e, $(if ($p[2]) { $eye + 9 } else { $eye }))
        }
        $w.FindName('Lap').Visibility = if ($state -in 'working', 'error' -and !$side -and !$prop) { 'Visible' } else { 'Collapsed' }
        $w.FindName('LapSide').Visibility = if ($side -and !$walk) { 'Visible' } else { 'Collapsed' }
        foreach ($j in 0..3) { $w.FindName("Leg$($j + 1)").Height = if ($walk -and ($j + $alt) % 2) { 5 } else { 12 } }
        $w.FindName('Glow').Opacity = 1 - 0.5 * $alt
    }
    # All pets asleep (or none on screen): tick once a second instead of four times, and hand unused memory back to Windows.
    if (!$script:drag) {
        $ms = if ($rest) { 1000 } else { 250 }
        if ($timer.Interval.TotalMilliseconds -ne $ms) {
            $timer.Interval = [TimeSpan]::FromMilliseconds($ms)
            if ($rest) { [GC]::Collect(); [void][W.U]::SetProcessWorkingSetSize([Diagnostics.Process]::GetCurrentProcess().Handle, [IntPtr]-1, [IntPtr]-1) }
        }
    }
})
$timer.Start()

$app = New-Object Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'
[void]$app.Run()
