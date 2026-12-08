# Generate app_icon.ico if missing (CI: binary icon is not pushed via snapshot)
$iconPath = "windows\runner\resources\app_icon.ico"
if (Test-Path $iconPath) { Write-Host "icon exists"; exit 0 }
New-Item -ItemType Directory -Force -Path (Split-Path $iconPath) | Out-Null
Add-Type -AssemblyName System.Drawing
$bmp = New-Object System.Drawing.Bitmap 256,256
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$bg = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255,18,18,28))
$g.FillRectangle($bg,0,0,256,256)
$gold = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255,245,197,66))
$pts = @((New-Object System.Drawing.Point 92,64),(New-Object System.Drawing.Point 92,192),(New-Object System.Drawing.Point 196,128))
$g.FillPolygon($gold,$pts)
$g.Dispose()
$ms = New-Object System.IO.MemoryStream
$bmp.Save($ms,[System.Drawing.Imaging.ImageFormat]::Png)
$png = $ms.ToArray()
$fs = [System.IO.File]::Create($iconPath)
$bw = New-Object System.IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
$bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
$bw.Write([uint16]1); $bw.Write([uint16]32)
$bw.Write([uint32]$png.Length); $bw.Write([uint32]22)
$bw.Write($png)
$bw.Close(); $fs.Close()
Write-Host "icon generated: $iconPath"
