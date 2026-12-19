@echo off
setlocal EnableExtensions DisableDelayedExpansion

set "SELF=%~f0"
set "TEMP_PS1=%TEMP%\osu_thumbnail_cache_%RANDOM%_%RANDOM%.ps1"

echo.
echo ==============================================
echo osu! Thumbnail Cache Generator
echo ==============================================
echo.
echo Preparing...
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command ^
  "$selfPath=$env:SELF;" ^
  "$tempPath=$env:TEMP_PS1;" ^
  "$content=[System.IO.File]::ReadAllText($selfPath);" ^
  "$marker='# === PS1_PAYLOAD_BEGIN ===';" ^
  "$index=$content.LastIndexOf($marker,[System.StringComparison]::Ordinal);" ^
  "if($index -lt 0){throw 'Embedded PowerShell payload was not found.'};" ^
  "$script=$content.Substring($index + $marker.Length).TrimStart([char]13,[char]10);" ^
  "$utf8=New-Object System.Text.UTF8Encoding($false);" ^
  "[System.IO.File]::WriteAllText($tempPath,$script,$utf8);"

if errorlevel 1 (
    echo.
    echo ==============================================
    echo ERROR
    echo ==============================================
    echo Failed to extract the embedded PowerShell script.
    echo.
    pause
    exit /b 1
)

if not exist "%TEMP_PS1%" (
    echo.
    echo ==============================================
    echo ERROR
    echo ==============================================
    echo Temporary PowerShell script was not created.
    echo.
    pause
    exit /b 1
)

echo Starting generator...
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%TEMP_PS1%"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
echo Cleaning up...

if exist "%TEMP_PS1%" (
    del /f /q "%TEMP_PS1%" >nul 2>&1
)

echo.

if "%EXIT_CODE%"=="0" (
    echo Generator finished successfully.
) else (
    echo Generator exited with code %EXIT_CODE%.
)

echo.
pause

exit /b %EXIT_CODE%


# === PS1_PAYLOAD_BEGIN ===

$ErrorActionPreference = 'Stop'

# ============================================================
# osu! Thumbnail Cache Generator
# ============================================================

Add-Type -AssemblyName System.Drawing

# ============================================================
# Paths
# ============================================================

$OsuRoot = Split-Path -Parent $env:SELF

$SongsPath = Join-Path $OsuRoot 'Songs'
$BtPath    = Join-Path $OsuRoot 'Data\bt'

# ============================================================
# Configuration
# ============================================================

$JpegQuality = 90

$SmallWidth  = 80
$SmallHeight = 60

$LargeWidth  = 160
$LargeHeight = 120

# ============================================================
# Statistics
# ============================================================

$Stats = [ordered]@{
    TotalFolders        = 0
    ProcessedFolders    = 0
    Generated           = 0
    Repaired            = 0
    SkippedExisting     = 0
    Failed              = 0
    NoSetID             = 0
    NoBackground        = 0
    MissingMainBeatmap  = 0
    NegativeSetID       = 0
    SetIDConflicts      = 0
    FolderDerivedSetID  = 0
}

$FailedItems =
    New-Object System.Collections.Generic.List[string]

$NoSetIDItems =
    New-Object System.Collections.Generic.List[string]

$NoBackgroundItems =
    New-Object System.Collections.Generic.List[string]

$ConflictItems =
    New-Object System.Collections.Generic.List[string]

$FolderDerivedItems =
    New-Object System.Collections.Generic.List[string]

# ============================================================
# Helper: positive integer
# ============================================================

function Test-PositiveInt {
    param(
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $number = 0L

    if (-not [long]::TryParse($Value.Trim(), [ref]$number)) {
        return $false
    }

    return ($number -gt 0)
}

# ============================================================
# Helper: folder SetID
# ============================================================

function Get-FolderSetID {
    param(
        [string]$FolderName
    )

    $match = [regex]::Match(
        $FolderName,
        '^\s*(\d+)(?:[\s_-].*)?\s*$'
    )

    if (-not $match.Success) {
        return $null
    }

    $value = $match.Groups[1].Value

    if (-not (Test-PositiveInt $value)) {
        return $null
    }

    return [long]$value
}

# ============================================================
# Parse .osu file
# ============================================================

function Get-BeatmapInfo {
    param(
        [string]$FilePath
    )

    $result = [ordered]@{
        Path             = $FilePath
        FileName         = [System.IO.Path]::GetFileName($FilePath)
        BeatmapID        = $null
        BeatmapSetID     = $null
        Mode             = $null
        Background       = $null
        HasNegativeSetID = $false
    }

    try {

        $lines = [System.IO.File]::ReadAllLines($FilePath)

        # ----------------------------------------------------
        # Basic metadata
        # ----------------------------------------------------

        foreach ($line in $lines) {

            if ($line -match '^\s*BeatmapID\s*:\s*(-?\d+)') {

                $result.BeatmapID = [long]$Matches[1]

                continue
            }

            if ($line -match '^\s*BeatmapSetID\s*:\s*(-?\d+)') {

                $result.BeatmapSetID = [long]$Matches[1]

                if ([long]$Matches[1] -lt 0) {
                    $result.HasNegativeSetID = $true
                }

                continue
            }

            if ($line -match '^\s*Mode\s*:\s*(\d+)') {

                $result.Mode = [int]$Matches[1]

                continue
            }
        }

        # ----------------------------------------------------
        # Background
        #
        # Only use [Events]:
        #
        # 0,0,"background.jpg",0,0
        #
        # Video files are ignored.
        # ----------------------------------------------------

        $inEvents = $false

        foreach ($line in $lines) {

            $trimmed = $line.Trim()

            if ($trimmed -eq '[Events]') {

                $inEvents = $true

                continue
            }

            if (
                $inEvents -and
                $trimmed -match '^\[.*\]'
            ) {
                break
            }

            if (-not $inEvents) {
                continue
            }

            if (
                $trimmed -match '^0\s*,\s*0\s*,\s*"([^"]+)"'
            ) {

                $candidate = $Matches[1].Trim()

                $extension =
                    [System.IO.Path]::GetExtension(
                        $candidate
                    ).ToLowerInvariant()

                $validExtensions = @(
                    '.jpg',
                    '.jpeg',
                    '.png',
                    '.bmp',
                    '.gif',
                    '.webp'
                )

                if ($validExtensions -contains $extension) {

                    $result.Background = $candidate

                    break
                }
            }
        }

        return [pscustomobject]$result
    }
    catch {

        return $null
    }
}

# ============================================================
# Find background file
# ============================================================

function Find-BackgroundFile {
    param(
        [string]$BeatmapFolder,
        [string]$BackgroundReference
    )

    if ([string]::IsNullOrWhiteSpace(
        $BackgroundReference
    )) {
        return $null
    }

    $relative =
        $BackgroundReference.Replace('/', '\')

    $fullPath =
        Join-Path $BeatmapFolder $relative

    if (
        Test-Path `
            -LiteralPath $fullPath `
            -PathType Leaf
    ) {
        return $fullPath
    }

    # --------------------------------------------------------
    # Fallback:
    # Search by filename if the relative path does not exist.
    # --------------------------------------------------------

    $fileName =
        [System.IO.Path]::GetFileName($relative)

    if ([string]::IsNullOrWhiteSpace($fileName)) {
        return $null
    }

    try {

        $found =
            Get-ChildItem `
                -LiteralPath $BeatmapFolder `
                -File `
                -Recurse `
                -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -ieq $fileName
            } |
            Select-Object -First 1

        if ($null -ne $found) {
            return $found.FullName
        }
    }
    catch {
    }

    return $null
}

# ============================================================
# Select main beatmap
# ============================================================

function Select-MainBeatmap {
    param(
        [object[]]$Beatmaps
    )

    if (
        $null -eq $Beatmaps -or
        $Beatmaps.Count -eq 0
    ) {
        return $null
    }

    # --------------------------------------------------------
    # Rule 1:
    # Valid positive BeatmapID exists
    #
    # Select lowest BeatmapID.
    # Filename is tie-breaker.
    # --------------------------------------------------------

    $withIDs = @(
        $Beatmaps |
        Where-Object {
            $null -ne $_.BeatmapID -and
            $_.BeatmapID -gt 0
        }
    )

    if ($withIDs.Count -gt 0) {

        return (
            $withIDs |
            Sort-Object `
                @{Expression = 'BeatmapID'; Ascending = $true},
                @{Expression = 'FileName'; Ascending = $true} |
            Select-Object -First 1
        )
    }

    # --------------------------------------------------------
    # Rule 2:
    # No valid BeatmapID
    #
    # Select first Mode: 0 by filename.
    # --------------------------------------------------------

    $mode0 = @(
        $Beatmaps |
        Where-Object {
            $null -ne $_.Mode -and
            $_.Mode -eq 0
        }
    )

    if ($mode0.Count -gt 0) {

        return (
            $mode0 |
            Sort-Object FileName |
            Select-Object -First 1
        )
    }

    return $null
}

# ============================================================
# Get SetID
# ============================================================

function Get-SetID {
    param(
        [object[]]$Beatmaps,
        [string]$FolderName
    )

    # --------------------------------------------------------
    # Rule 1:
    # Use valid positive BeatmapSetID from .osu files.
    #
    # If multiple IDs exist:
    # use the most frequent one.
    # --------------------------------------------------------

    $validIDs = @(
        $Beatmaps |
        Where-Object {
            $null -ne $_.BeatmapSetID -and
            $_.BeatmapSetID -gt 0
        } |
        ForEach-Object {
            [long]$_.BeatmapSetID
        }
    )

    if ($validIDs.Count -gt 0) {

        $groups = @(
            $validIDs |
            Group-Object |
            Sort-Object `
                @{Expression = 'Count'; Ascending = $false},
                @{Expression = {[long]$_.Name}; Ascending = $true}
        )

        $selected =
            [long]$groups[0].Name

        # ----------------------------------------------------
        # Detect conflict
        # ----------------------------------------------------

        $uniqueIDs = @(
            $validIDs |
            Sort-Object -Unique
        )

        if ($uniqueIDs.Count -gt 1) {

            $Stats.SetIDConflicts++

            $ConflictItems.Add(
                "$FolderName -> " +
                ($uniqueIDs -join ', ')
            )
        }

        return @{
            ID     = $selected
            Source = 'osu'
        }
    }

    # --------------------------------------------------------
    # Check negative SetID
    # --------------------------------------------------------

    $hasNegative = @(
        $Beatmaps |
        Where-Object {
            $_.HasNegativeSetID
        }
    ).Count -gt 0

    if ($hasNegative) {

        $Stats.NegativeSetID++
    }

    # --------------------------------------------------------
    # Rule 2:
    # Folder leading number
    # --------------------------------------------------------

    $folderID =
        Get-FolderSetID $FolderName

    if ($null -ne $folderID) {

        $Stats.FolderDerivedSetID++

        $FolderDerivedItems.Add(
            "$FolderName -> $folderID"
        )

        return @{
            ID     = $folderID
            Source = 'folder'
        }
    }

    # --------------------------------------------------------
    # Rule 3:
    # No SetID
    # --------------------------------------------------------

    return $null
}

# ============================================================
# Validate thumbnail
# ============================================================

function Test-Thumbnail {
    param(
        [string]$Path,
        [int]$Width,
        [int]$Height
    )

    if (
        -not (
            Test-Path `
                -LiteralPath $Path `
                -PathType Leaf
        )
    ) {
        return $false
    }

    $image = $null

    try {

        $image =
            [System.Drawing.Image]::FromFile($Path)

        return (
            $image.Width -eq $Width -and
            $image.Height -eq $Height
        )
    }
    catch {

        return $false
    }
    finally {

        if ($null -ne $image) {
            $image.Dispose()
        }
    }
}

# ============================================================
# Save JPEG
# ============================================================

function Save-JpegQuality90 {
    param(
        [System.Drawing.Bitmap]$Bitmap,
        [string]$Path
    )

    $encoder =
        [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() |
        Where-Object {
            $_.MimeType -eq 'image/jpeg'
        } |
        Select-Object -First 1

    if ($null -eq $encoder) {
        throw 'JPEG encoder not found.'
    }

    $parameters =
        New-Object System.Drawing.Imaging.EncoderParameters(1)

    try {

        $qualityParameter =
            New-Object System.Drawing.Imaging.EncoderParameter(
                [System.Drawing.Imaging.Encoder]::Quality,
                [long]$JpegQuality
            )

        $parameters.Param[0] =
            $qualityParameter

        $Bitmap.Save(
            $Path,
            $encoder,
            $parameters
        )
    }
    finally {

        $parameters.Dispose()
    }
}

# ============================================================
# Create thumbnail
# ============================================================

function New-Thumbnail {
    param(
        [string]$SourcePath,
        [string]$OutputPath,
        [int]$TargetWidth,
        [int]$TargetHeight
    )

    $source = $null
    $bitmap = $null
    $graphics = $null

    $tempPath =
        "$OutputPath.tmp"

    try {

        if (
            Test-Path `
                -LiteralPath $tempPath
        ) {

            Remove-Item `
                -LiteralPath $tempPath `
                -Force `
                -ErrorAction SilentlyContinue
        }

        # ----------------------------------------------------
        # Load source
        # ----------------------------------------------------

        $source =
            [System.Drawing.Image]::FromFile(
                $SourcePath
            )

        if (
            $source.Width -le 0 -or
            $source.Height -le 0
        ) {
            throw 'Invalid source image dimensions.'
        }

        # ----------------------------------------------------
        # Center crop to 4:3
        # ----------------------------------------------------

        $sourceRatio =
            $source.Width /
            [double]$source.Height

        $targetRatio =
            $TargetWidth /
            [double]$TargetHeight

        if ($sourceRatio -gt $targetRatio) {

            $cropHeight =
                $source.Height

            $cropWidth =
                [int][math]::Round(
                    $cropHeight * $targetRatio
                )

            $cropX =
                [int][math]::Floor(
                    ($source.Width - $cropWidth) / 2
                )

            $cropY = 0
        }
        else {

            $cropWidth =
                $source.Width

            $cropHeight =
                [int][math]::Round(
                    $cropWidth / $targetRatio
                )

            $cropX = 0

            $cropY =
                [int][math]::Floor(
                    ($source.Height - $cropHeight) / 2
                )
        }

        if (
            $cropWidth -le 0 -or
            $cropHeight -le 0
        ) {
            throw 'Invalid crop dimensions.'
        }

        # ----------------------------------------------------
        # Create output bitmap
        # ----------------------------------------------------

        $bitmap =
            New-Object System.Drawing.Bitmap(
                $TargetWidth,
                $TargetHeight,
                [System.Drawing.Imaging.PixelFormat]::Format24bppRgb
            )

        $graphics =
            [System.Drawing.Graphics]::FromImage(
                $bitmap
            )

        $graphics.CompositingMode =
            [System.Drawing.Drawing2D.CompositingMode]::SourceCopy

        $graphics.CompositingQuality =
            [System.Drawing.Drawing2D.CompositingQuality]::HighQuality

        $graphics.InterpolationMode =
            [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

        $graphics.SmoothingMode =
            [System.Drawing.Drawing2D.SmoothingMode]::HighQuality

        $graphics.PixelOffsetMode =
            [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality

        $destination =
            New-Object System.Drawing.Rectangle(
                0,
                0,
                $TargetWidth,
                $TargetHeight
            )

        $sourceRectangle =
            New-Object System.Drawing.Rectangle(
                $cropX,
                $cropY,
                $cropWidth,
                $cropHeight
            )

        $graphics.DrawImage(
            $source,
            $destination,
            $sourceRectangle,
            [System.Drawing.GraphicsUnit]::Pixel
        )

        $graphics.Flush()

        # ----------------------------------------------------
        # Save temporary JPEG
        # ----------------------------------------------------

        Save-JpegQuality90 `
            -Bitmap $bitmap `
            -Path $tempPath

        # ----------------------------------------------------
        # Verify generated image
        # ----------------------------------------------------

        if (
            -not (
                Test-Thumbnail `
                    -Path $tempPath `
                    -Width $TargetWidth `
                    -Height $TargetHeight
            )
        ) {
            throw 'Generated thumbnail verification failed.'
        }

        # ----------------------------------------------------
        # Atomic replace
        # ----------------------------------------------------

        if (
            Test-Path `
                -LiteralPath $OutputPath
        ) {

            Remove-Item `
                -LiteralPath $OutputPath `
                -Force
        }

        Move-Item `
            -LiteralPath $tempPath `
            -Destination $OutputPath `
            -Force
    }
    finally {

        if ($null -ne $graphics) {
            $graphics.Dispose()
        }

        if ($null -ne $bitmap) {
            $bitmap.Dispose()
        }

        if ($null -ne $source) {
            $source.Dispose()
        }

        if (
            Test-Path `
                -LiteralPath $tempPath
        ) {

            Remove-Item `
                -LiteralPath $tempPath `
                -Force `
                -ErrorAction SilentlyContinue
        }
    }
}

# ============================================================
# Startup validation
# ============================================================

Write-Host "osu! root: $OsuRoot"
Write-Host "Songs:      $SongsPath"
Write-Host "Cache:      $BtPath"
Write-Host ""

if (
    -not (
        Test-Path `
            -LiteralPath $SongsPath `
            -PathType Container
    )
) {

    throw "Songs folder was not found: $SongsPath"
}

if (
    -not (
        Test-Path `
            -LiteralPath $BtPath `
            -PathType Container
    )
) {

    New-Item `
        -ItemType Directory `
        -Path $BtPath `
        -Force |
        Out-Null
}

# ============================================================
# Select mode
# ============================================================

Write-Host "Select mode:"
Write-Host ""
Write-Host "  [1] Missing only"
Write-Host "  [2] Regenerate all"
Write-Host "  [3] Missing / repair invalid"
Write-Host ""

$Mode =
    Read-Host "Enter mode"

if ($Mode -notin @('1', '2', '3')) {

    Write-Host ""

    Write-Host `
        "Invalid mode. Defaulting to 1 (Missing only)."

    $Mode = '1'
}

Write-Host ""
Write-Host "Scanning Songs..."
Write-Host ""

# ============================================================
# Get folders
# ============================================================

$SongFolders = @(
    Get-ChildItem `
        -LiteralPath $SongsPath `
        -Directory `
        -ErrorAction Stop |
    Sort-Object Name
)

$Stats.TotalFolders =
    $SongFolders.Count

$total =
    $SongFolders.Count

$current = 0

Write-Host `
    "Found $total beatmap folders."

Write-Host ""

# ============================================================
# Main processing loop
# ============================================================

foreach ($folder in $SongFolders) {

    $current++

    $folderName =
        $folder.Name

    $folderPath =
        $folder.FullName

    # --------------------------------------------------------
    # Progress window only
    # --------------------------------------------------------

    if ($total -gt 0) {

        $percent =
            [int](
                ($current / $total) * 100
            )
    }
    else {

        $percent = 100
    }

    Write-Progress `
        -Activity "Generating osu! thumbnails" `
        -Status "[$current/$total] $folderName" `
        -PercentComplete $percent

    try {

        # ----------------------------------------------------
        # Find .osu files
        # ----------------------------------------------------

        $osuFiles = @(
            Get-ChildItem `
                -LiteralPath $folderPath `
                -Filter '*.osu' `
                -File `
                -ErrorAction SilentlyContinue |
            Sort-Object Name
        )

        if ($osuFiles.Count -eq 0) {
            continue
        }

        # ----------------------------------------------------
        # Parse beatmaps
        # ----------------------------------------------------

        $beatmaps =
            New-Object System.Collections.Generic.List[object]

        foreach ($osuFile in $osuFiles) {

            $info =
                Get-BeatmapInfo `
                    $osuFile.FullName

            if ($null -ne $info) {

                $beatmaps.Add($info)
            }
        }

        if ($beatmaps.Count -eq 0) {

            $Stats.Failed++

            $FailedItems.Add(
                "$folderName -> unable to read .osu files"
            )

            continue
        }

        # ----------------------------------------------------
        # Determine SetID
        # ----------------------------------------------------

        $setInfo =
            Get-SetID `
                -Beatmaps $beatmaps.ToArray() `
                -FolderName $folderName

        if ($null -eq $setInfo) {

            $Stats.NoSetID++

            $NoSetIDItems.Add(
                $folderName
            )

            continue
        }

        $setID =
            [long]$setInfo.ID

        # ----------------------------------------------------
        # Determine main beatmap
        # ----------------------------------------------------

        $mainBeatmap =
            Select-MainBeatmap `
                -Beatmaps $beatmaps.ToArray()

        if ($null -eq $mainBeatmap) {

            $Stats.MissingMainBeatmap++

            $FailedItems.Add(
                "$folderName -> no suitable main beatmap"
            )

            continue
        }

        # ----------------------------------------------------
        # Background reference
        # ----------------------------------------------------

        $backgroundReference =
            $mainBeatmap.Background

        if (
            [string]::IsNullOrWhiteSpace(
                $backgroundReference
            )
        ) {

            $Stats.NoBackground++

            $NoBackgroundItems.Add(
                "$folderName -> $setID -> $($mainBeatmap.FileName)"
            )

            continue
        }

        # ----------------------------------------------------
        # Find actual background
        # ----------------------------------------------------

        $backgroundPath =
            Find-BackgroundFile `
                -BeatmapFolder $folderPath `
                -BackgroundReference $backgroundReference

        if ($null -eq $backgroundPath) {

            $Stats.NoBackground++

            $NoBackgroundItems.Add(
                "$folderName -> $setID -> $backgroundReference"
            )

            continue
        }

        # ----------------------------------------------------
        # Output paths
        # ----------------------------------------------------

        $smallPath =
            Join-Path `
                $BtPath `
                "$setID.jpg"

        $largePath =
            Join-Path `
                $BtPath `
                "${setID}l.jpg"

        # ----------------------------------------------------
        # Check current thumbnails
        # ----------------------------------------------------

        $smallValid =
            Test-Thumbnail `
                -Path $smallPath `
                -Width $SmallWidth `
                -Height $SmallHeight

        $largeValid =
            Test-Thumbnail `
                -Path $largePath `
                -Width $LargeWidth `
                -Height $LargeHeight

        $needsSmall = $false
        $needsLarge = $false

        switch ($Mode) {

            # ------------------------------------------------
            # Missing only
            # ------------------------------------------------

            '1' {

                $needsSmall =
                    -not $smallValid

                $needsLarge =
                    -not $largeValid
            }

            # ------------------------------------------------
            # Regenerate all
            # ------------------------------------------------

            '2' {

                $needsSmall = $true
                $needsLarge = $true
            }

            # ------------------------------------------------
            # Missing / repair invalid
            # ------------------------------------------------

            '3' {

                $needsSmall =
                    -not $smallValid

                $needsLarge =
                    -not $largeValid
            }
        }

        # ----------------------------------------------------
        # Nothing to do
        # ----------------------------------------------------

        if (
            -not $needsSmall -and
            -not $needsLarge
        ) {

            $Stats.SkippedExisting++

            continue
        }

        # ----------------------------------------------------
        # Generate small
        # ----------------------------------------------------

        $smallDone = $false
        $largeDone = $false

        if ($needsSmall) {

            $wasExisting =
                Test-Path `
                    -LiteralPath $smallPath

            try {

                New-Thumbnail `
                    -SourcePath $backgroundPath `
                    -OutputPath $smallPath `
                    -TargetWidth $SmallWidth `
                    -TargetHeight $SmallHeight

                if ($wasExisting) {

                    $Stats.Repaired++
                }
                else {

                    $Stats.Generated++
                }

                $smallDone = $true
            }
            catch {

                $Stats.Failed++

                $FailedItems.Add(
                    "$folderName -> $setID -> 80x60: " +
                    $_.Exception.Message
                )
            }
        }

        # ----------------------------------------------------
        # Generate large
        # ----------------------------------------------------

        if ($needsLarge) {

            $wasExisting =
                Test-Path `
                    -LiteralPath $largePath

            try {

                New-Thumbnail `
                    -SourcePath $backgroundPath `
                    -OutputPath $largePath `
                    -TargetWidth $LargeWidth `
                    -TargetHeight $LargeHeight

                if ($wasExisting) {

                    $Stats.Repaired++
                }
                else {

                    $Stats.Generated++
                }

                $largeDone = $true
            }
            catch {

                $Stats.Failed++

                $FailedItems.Add(
                    "$folderName -> $setID -> 160x120: " +
                    $_.Exception.Message
                )
            }
        }

        # ----------------------------------------------------
        # Folder successfully processed
        # ----------------------------------------------------

        if (
            $smallDone -or
            $largeDone
        ) {

            $Stats.ProcessedFolders++
        }
    }
    catch {

        $Stats.Failed++

        $FailedItems.Add(
            "$folderName -> " +
            $_.Exception.Message
        )
    }
}

# ============================================================
# Finish progress bar
# ============================================================

Write-Progress `
    -Activity "Generating osu! thumbnails" `
    -Completed

# ============================================================
# Final report
# ============================================================

Write-Host ""
Write-Host "=============================================="
Write-Host "Finished"
Write-Host "=============================================="
Write-Host ""

Write-Host (
    "Folders scanned       : " +
    $Stats.TotalFolders
)

Write-Host (
    "Folders processed     : " +
    $Stats.ProcessedFolders
)

Write-Host (
    "Generated thumbnails  : " +
    $Stats.Generated
)

Write-Host (
    "Repaired thumbnails   : " +
    $Stats.Repaired
)

Write-Host (
    "Already valid/skipped : " +
    $Stats.SkippedExisting
)

Write-Host (
    "Failed                : " +
    $Stats.Failed
)

Write-Host (
    "No SetID              : " +
    $Stats.NoSetID
)

Write-Host (
    "No background         : " +
    $Stats.NoBackground
)

Write-Host (
    "No main beatmap       : " +
    $Stats.MissingMainBeatmap
)

Write-Host (
    "Negative SetID        : " +
    $Stats.NegativeSetID
)

Write-Host (
    "SetID conflicts       : " +
    $Stats.SetIDConflicts
)

Write-Host (
    "Folder-derived SetID  : " +
    $Stats.FolderDerivedSetID
)

# ============================================================
# Failed
# ============================================================

if ($FailedItems.Count -gt 0) {

    Write-Host ""
    Write-Host "----------------------------------------------"
    Write-Host "FAILED"
    Write-Host "----------------------------------------------"

    foreach ($item in $FailedItems) {

        Write-Host "  $item"
    }
}

# ============================================================
# No SetID
# ============================================================

if ($NoSetIDItems.Count -gt 0) {

    Write-Host ""
    Write-Host "----------------------------------------------"
    Write-Host "NO SETID"
    Write-Host "----------------------------------------------"

    foreach ($item in $NoSetIDItems) {

        Write-Host "  $item"
    }
}

# ============================================================
# No Background
# ============================================================

if ($NoBackgroundItems.Count -gt 0) {

    Write-Host ""
    Write-Host "----------------------------------------------"
    Write-Host "NO BACKGROUND"
    Write-Host "----------------------------------------------"

    foreach ($item in $NoBackgroundItems) {

        Write-Host "  $item"
    }
}

# ============================================================
# SetID conflicts
# ============================================================

if ($ConflictItems.Count -gt 0) {

    Write-Host ""
    Write-Host "----------------------------------------------"
    Write-Host "SETID CONFLICTS"
    Write-Host "----------------------------------------------"

    foreach ($item in $ConflictItems) {

        Write-Host "  $item"
    }
}

# ============================================================
# Folder-derived SetIDs
# ============================================================

if ($FolderDerivedItems.Count -gt 0) {

    Write-Host ""
    Write-Host "----------------------------------------------"
    Write-Host "FOLDER-DERIVED SETIDS"
    Write-Host "----------------------------------------------"

    foreach ($item in $FolderDerivedItems) {

        Write-Host "  $item"
    }
}

# ============================================================
# Final path
# ============================================================

Write-Host ""
Write-Host "Thumbnail cache path:"
Write-Host "  $BtPath"
Write-Host ""

# ============================================================
# Exit code
# ============================================================

if ($Stats.Failed -gt 0) {

    exit 1
}

exit 0
