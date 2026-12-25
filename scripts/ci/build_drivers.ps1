param(
    [string]$CertSubject = "pipa-ci-test-signing",
    [string]$OutDistDir = "dist",
    [switch]$IncludeAllSources
)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

Write-Host "=== Discovering Build Toolchain ===" -ForegroundColor Cyan

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) { throw "vswhere.exe not found at $vswhere" }
$vsPath = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -property installationPath
if (-not $vsPath) { throw "Visual Studio 2022 installation not found" }
$msbuild = Join-Path $vsPath 'MSBuild\Current\Bin\amd64\MSBuild.exe'
$vsDevCmd = Join-Path $vsPath 'Common7\Tools\VsDevCmd.bat'
if (-not (Test-Path $msbuild)) { throw "MSBuild.exe not found at $msbuild" }
if (-not (Test-Path $vsDevCmd)) { throw "VsDevCmd.bat not found at $vsDevCmd" }
Write-Host "Visual Studio: $vsPath"
Write-Host "MSBuild:       $msbuild"

$kitsRoot = "${env:ProgramFiles(x86)}\Windows Kits\10"
if (-not (Test-Path $kitsRoot)) { throw "Windows Kits 10 not found at $kitsRoot" }

$wdkVer = Get-ChildItem "$kitsRoot\Include" -Directory | Where-Object {
    (Test-Path (Join-Path $_.FullName 'km\ntddk.h')) -and
    (Test-Path "$kitsRoot\Lib\$($_.Name)\km\arm64\ntoskrnl.lib")
} | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
if (-not $wdkVer) { throw "No WDK version found with ARM64 km headers and libraries under $kitsRoot" }

$binDir = Get-ChildItem "$kitsRoot\bin" -Directory | Where-Object {
    ((Test-Path (Join-Path $_.FullName 'x86\inf2cat.exe')) -or (Test-Path (Join-Path $_.FullName 'x64\inf2cat.exe'))) -and
    (Test-Path (Join-Path $_.FullName 'x64\signtool.exe'))
} | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (-not $binDir) { throw "No Windows Kits bin directory found with inf2cat.exe and signtool.exe" }

$inf2cat = Join-Path $binDir.FullName 'x86\inf2cat.exe'
if (-not (Test-Path $inf2cat)) { $inf2cat = Join-Path $binDir.FullName 'x64\inf2cat.exe' }
$signtool = Join-Path $binDir.FullName 'x64\signtool.exe'

$clangCl = $null
$lldLink = $null
foreach ($candidateDir in @(
    "$env:ProgramFiles\LLVM\bin",
    (Join-Path $vsPath 'VC\Tools\Llvm\x64\bin'),
    (Join-Path $vsPath 'VC\Tools\Llvm\ARM64\bin')
)) {
    if ((Test-Path (Join-Path $candidateDir 'clang-cl.exe')) -and (Test-Path (Join-Path $candidateDir 'lld-link.exe'))) {
        $clangCl = Join-Path $candidateDir 'clang-cl.exe'
        $lldLink = Join-Path $candidateDir 'lld-link.exe'
        break
    }
}
if (-not $clangCl) {
    $cmdClang = Get-Command clang-cl.exe -ErrorAction SilentlyContinue
    $cmdLld = Get-Command lld-link.exe -ErrorAction SilentlyContinue
    if ($cmdClang -and $cmdLld) {
        $clangCl = $cmdClang.Source
        $lldLink = $cmdLld.Source
    }
}
if (-not $clangCl -or -not $lldLink) { throw "clang-cl.exe / lld-link.exe not found (required for pipa-audio)" }

Write-Host "WDK Version:   $wdkVer"
Write-Host "Kits Bin:      $($binDir.FullName)"
Write-Host "Inf2Cat:       $inf2cat"
Write-Host "SignTool:      $signtool"
Write-Host "clang-cl:      $clangCl"
Write-Host "lld-link:      $lldLink"

$nowUtc = [DateTime]::UtcNow
$buildDate = $nowUtc.ToString('MM/dd/yyyy', [Globalization.CultureInfo]::InvariantCulture)
$buildVer = "{0}.{1}.{2}.{3}" -f $nowUtc.ToString('yy'), $nowUtc.ToString('MMdd'), $nowUtc.ToString('HHmm'), $nowUtc.ToString('ss')
$driverVer = "$buildDate,$buildVer"
Write-Host "DriverVer:     $driverVer" -ForegroundColor Cyan

function Set-InfDriverVer {
    param([Parameter(Mandatory = $true)][string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $encoding = [Text.UTF8Encoding]::new($false)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $encoding = [Text.UTF8Encoding]::new($true)
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $encoding = [Text.UnicodeEncoding]::new($false, $true)
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $encoding = [Text.UnicodeEncoding]::new($true, $true)
    }
    $text = [IO.File]::ReadAllText($Path, $encoding)
    if ($text -notmatch '(?im)^\s*DriverVer\s*=') {
        throw "DriverVer entry not found in $Path"
    }
    $updated = [regex]::Replace($text, '(?im)^(\s*DriverVer\s*=\s*).*$', {
        param($m) $m.Groups[1].Value + $driverVer
    })
    [IO.File]::WriteAllText($Path, $updated, $encoding)
}

function Invoke-SignFile {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$Thumbprint
    )
    & $signtool sign /fd SHA256 /sha1 $Thumbprint $FilePath
    if ($LASTEXITCODE -ne 0) {
        throw "signtool failed for $FilePath (exit $LASTEXITCODE)"
    }
}

function New-SignedCatalog {
    param(
        [Parameter(Mandatory = $true)][string]$DriverDir,
        [Parameter(Mandatory = $true)][string]$InfName,
        [Parameter(Mandatory = $true)][string[]]$PayloadFiles,
        [Parameter(Mandatory = $true)][string]$CatName,
        [Parameter(Mandatory = $true)][string]$Thumbprint
    )
    $tmpCat = Join-Path ([IO.Path]::GetTempPath()) ("pipa_cat_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpCat -Force | Out-Null
    try {
        Copy-Item (Join-Path $DriverDir $InfName) $tmpCat -Force
        foreach ($pf in $PayloadFiles) {
            Copy-Item (Join-Path $DriverDir $pf) $tmpCat -Force
        }
        & $inf2cat /os:10_NI_ARM64 /driver:$tmpCat
        if ($LASTEXITCODE -ne 0) {
            throw "Inf2Cat failed for $DriverDir ($InfName)"
        }
        $builtCat = Join-Path $tmpCat $CatName
        if (-not (Test-Path $builtCat)) {
            throw "Expected catalog not generated: $builtCat"
        }
        Invoke-SignFile -FilePath $builtCat -Thumbprint $Thumbprint
        Copy-Item $builtCat (Join-Path $DriverDir $CatName) -Force
    } finally {
        Remove-Item $tmpCat -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Export-OfflineCaReg {
    param(
        [Parameter(Mandatory = $true)][System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,
        [Parameter(Mandatory = $true)][string]$OutRegPath
    )
    $tp = $Certificate.Thumbprint.ToUpperInvariant()
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    try {
        $sha1 = $Certificate.GetCertHash()
        $bw.Write([uint32]3)
        $bw.Write([uint32]1)
        $bw.Write([uint32]$sha1.Length)
        $bw.Write($sha1)

        $raw = $Certificate.RawData
        $bw.Write([uint32]32)
        $bw.Write([uint32]1)
        $bw.Write([uint32]$raw.Length)
        $bw.Write($raw)
        $bw.Flush()
        $blobBytes = $ms.ToArray()
    } finally {
        $bw.Dispose()
        $ms.Dispose()
    }

    $hexList = $blobBytes | ForEach-Object { $_.ToString('x2') }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"Blob"=hex:')
    for ($i = 0; $i -lt $hexList.Count; $i++) {
        [void]$sb.Append($hexList[$i])
        if ($i -lt $hexList.Count - 1) {
            [void]$sb.Append(',')
            if ((($i + 1) % 25) -eq 0) {
                [void]$sb.Append("\`r`n  ")
            }
        }
    }
    $blobBlock = $sb.ToString()
    $regContent = @"
Windows Registry Editor Version 5.00

[HKEY_LOCAL_MACHINE\OFFSW\Microsoft\SystemCertificates\ROOT\Certificates\$tp]
$blobBlock

[HKEY_LOCAL_MACHINE\OFFSW\Microsoft\SystemCertificates\TrustedPublisher\Certificates\$tp]
$blobBlock

"@
    [IO.File]::WriteAllText($OutRegPath, $regContent, [Text.Encoding]::Unicode)
}

$certDir = Join-Path $RepoRoot 'Cert'
New-Item -ItemType Directory -Path $certDir -Force | Out-Null

$cert = New-SelfSignedCertificate -Type CodeSigningCert `
    -Subject "CN=$CertSubject" `
    -CertStoreLocation 'Cert:\CurrentUser\My' `
    -KeyExportPolicy NonExportable `
    -HashAlgorithm SHA256 `
    -NotAfter (Get-Date).AddYears(10)
$thumbprint = $cert.Thumbprint.ToUpperInvariant()
Write-Host "Created ephemeral test signing cert: CN=$CertSubject ($thumbprint)" -ForegroundColor Green

try {
    $cerPath = Join-Path $certDir 'pipa_test_cert.cer'
    Export-Certificate -Cert $cert -FilePath $cerPath -Type CERT -Force | Out-Null
    $regPath = Join-Path $certDir 'pipa_test_cert_ca.reg'
    Export-OfflineCaReg -Certificate $cert -OutRegPath $regPath
    $tmpRegTest = Join-Path ([IO.Path]::GetTempPath()) ("pipa_reg_test_" + [guid]::NewGuid().ToString('N') + '.reg')
    try {
        $testRegBody = [IO.File]::ReadAllText($regPath, [Text.Encoding]::Unicode).Replace('HKEY_LOCAL_MACHINE\OFFSW', 'HKEY_CURRENT_USER\Software\PipaRegVerify')
        [IO.File]::WriteAllText($tmpRegTest, $testRegBody, [Text.Encoding]::Unicode)
        & reg.exe import $tmpRegTest
        if ($LASTEXITCODE -ne 0) { throw "reg.exe failed to validate generated .reg file" }
        & reg.exe delete 'HKCU\Software\PipaRegVerify' /f | Out-Null
    } finally {
        Remove-Item $tmpRegTest -Force -ErrorAction SilentlyContinue
    }

    $installCmdPath = Join-Path $certDir 'install_cert.cmd'
    $installCmd = @"
@echo off
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
certutil -addstore -f Root "%~dp0pipa_test_cert.cer"
certutil -addstore -f TrustedPublisher "%~dp0pipa_test_cert.cer"
echo Installed pipa test signing certificate into Root and TrustedPublisher stores.
pause
"@
    [IO.File]::WriteAllText($installCmdPath, $installCmd, [Text.Encoding]::ASCII)

    # 1. Build MSBuild kernel drivers under Drivers/
    $msbuildDrivers = @(
        @{ RelDir = 'Drivers\Backlight\ktz8866';  Proj = 'ktz8866.vcxproj';    Name = 'ktz8866';    HasInf = $true },
        @{ RelDir = 'Drivers\Touch\nt36532spi';   Proj = 'nt36532spi.vcxproj'; Name = 'nt36532spi'; HasInf = $true },
        @{ RelDir = 'Drivers\Battery\pipabatt';   Proj = 'pipabatt.vcxproj';   Name = 'pipabatt';   HasInf = $true },
        @{ RelDir = 'Drivers\Bluetooth\pipabt';   Proj = 'pipabt.vcxproj';     Name = 'pipabt';     HasInf = $true },
        @{ RelDir = 'Drivers\Power\pipapwr';      Proj = 'pipapwr.vcxproj';    Name = 'pipapwr';    HasInf = $true },
        @{ RelDir = 'Drivers\Camera\pipacam';     Proj = 'pipacam.vcxproj';    Name = 'pipacam';    HasInf = $true },
        @{ RelDir = 'Drivers\Graphics\pipagpu';   Proj = 'pipagpu.vcxproj';    Name = 'pipagpu';    HasInf = $false }
    )

    foreach ($drv in $msbuildDrivers) {
        $drvDir = Join-Path $RepoRoot $drv.RelDir
        $projPath = Join-Path $drvDir $drv.Proj
        $name = $drv.Name
        Write-Host "`n=== Building $name ($($drv.RelDir)) ===" -ForegroundColor Cyan

        Remove-Item (Join-Path $drvDir 'ARM64') -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item (Join-Path $drvDir "$name.sys"), (Join-Path $drvDir "$name.inf"), (Join-Path $drvDir "$name.cat") -Force -ErrorAction SilentlyContinue

        & $msbuild $projPath /m /p:Configuration=Release /p:Platform=ARM64 /p:SignMode=Off /p:EnableInf2cat=false /p:WindowsTargetPlatformVersion=$wdkVer /v:minimal
        if ($LASTEXITCODE -ne 0) { throw "MSBuild failed for $name" }

        $builtSys = Get-ChildItem (Join-Path $drvDir 'ARM64') -Recurse -Filter "$name.sys" -File | Select-Object -First 1
        if (-not $builtSys) { throw "Built driver binary not found: $name.sys under $drvDir\ARM64" }
        $dstSys = Join-Path $drvDir "$name.sys"
        Copy-Item $builtSys.FullName $dstSys -Force
        Invoke-SignFile -FilePath $dstSys -Thumbprint $thumbprint

        if ($drv.HasInf) {
            $builtInf = Get-ChildItem (Join-Path $drvDir 'ARM64') -Recurse -Filter "$name.inf" -File | Select-Object -First 1
            if (-not $builtInf) { throw "Stamped INF not found: $name.inf under $drvDir\ARM64" }
            $dstInf = Join-Path $drvDir "$name.inf"
            Copy-Item $builtInf.FullName $dstInf -Force
            Set-InfDriverVer -Path $dstInf
            New-SignedCatalog -DriverDir $drvDir -InfName "$name.inf" -PayloadFiles @("$name.sys") -CatName "$name.cat" -Thumbprint $thumbprint
        }

        Remove-Item (Join-Path $drvDir 'ARM64') -Recurse -Force -ErrorAction SilentlyContinue
    }

    # 2. Build SM8250 PEP (qcpep.sys + qcpep8250.inf + qcpep.cat -> Platform/Drivers/SOC/PEP/)
    Write-Host "`n=== Building qcpep8250 (Platform/Drivers/SOC/PEP) ===" -ForegroundColor Cyan
    $pepBase = Join-Path $RepoRoot 'Platform\Drivers\SOC\PEP'
    $pepRepo = Join-Path $pepBase 'QualcommPEP'
    $pepSln = Join-Path $pepRepo 'QcPep8250.sln'
    Remove-Item (Join-Path $pepRepo 'ARM64'), (Join-Path $pepRepo 'qcpep8250\ARM64') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $pepBase 'qcpep.sys'), (Join-Path $pepBase 'qcpep8250.inf'), (Join-Path $pepBase 'qcpep.cat') -Force -ErrorAction SilentlyContinue

    & $msbuild $pepSln /m /p:Configuration=Release /p:Platform=ARM64 /p:SignMode=Off /p:EnableInf2cat=false /p:WindowsTargetPlatformVersion=$wdkVer /v:minimal
    if ($LASTEXITCODE -ne 0) { throw "MSBuild failed for QcPep8250.sln" }

    $pepSys = Get-ChildItem $pepRepo -Recurse -Filter 'qcpep.sys' -File | Where-Object { $_.FullName -match '\\ARM64\\Release\\' } | Select-Object -First 1
    if (-not $pepSys) { throw "qcpep.sys not found under $pepRepo" }
    $dstPepSys = Join-Path $pepBase 'qcpep.sys'
    Copy-Item $pepSys.FullName $dstPepSys -Force
    Invoke-SignFile -FilePath $dstPepSys -Thumbprint $thumbprint

    $pepInf = Get-ChildItem $pepRepo -Recurse -Filter 'qcpep8250.inf' -File | Where-Object { $_.FullName -match '\\ARM64\\Release\\' } | Select-Object -First 1
    if (-not $pepInf) {
        $pepInf = Get-Item (Join-Path $pepRepo 'inf\qcpep8250.inx')
    }
    $dstPepInf = Join-Path $pepBase 'qcpep8250.inf'
    Copy-Item $pepInf.FullName $dstPepInf -Force
    Set-InfDriverVer -Path $dstPepInf
    New-SignedCatalog -DriverDir $pepBase -InfName 'qcpep8250.inf' -PayloadFiles @('qcpep.sys') -CatName 'qcpep.cat' -Thumbprint $thumbprint

    Remove-Item (Join-Path $pepRepo 'ARM64'), (Join-Path $pepRepo 'qcpep8250\ARM64'), (Join-Path $pepRepo 'build') -Recurse -Force -ErrorAction SilentlyContinue

    # 3. Build pipa-audio using clang-cl + lld-link against WDK
    Write-Host "`n=== Building pipa-audio (Drivers/Audio/pipa-audio) ===" -ForegroundColor Cyan
    $audioDir = Join-Path $RepoRoot 'Drivers\Audio\pipa-audio'
    $audioObjDir = Join-Path ([IO.Path]::GetTempPath()) ("pipa_audio_obj_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $audioObjDir -Force | Out-Null
    try {
        $kitInc = "$kitsRoot\Include\$wdkVer"
        $kmLib = "$kitsRoot\Lib\$wdkVer\km\arm64"
        $commonFlags = @(
            '--target=aarch64-pc-windows-msvc',
            '/nologo', '/c', '/kernel', '/O2', '/GS-', '/Gy', '/Zp8', '/W3',
            '-Wno-microsoft-anon-tag', '-Wno-pragma-pack', '-Wno-ignored-pragma-intrinsic',
            '-Wno-unknown-pragmas', '-Wno-nonportable-include-path',
            '-Wno-unused-variable', '-Wno-unused-function',
            '-fms-compatibility-version=19.40',
            '/D_ARM64_', '/DARM64', '/D_WIN64', '/DSTD_CALL', '/DCONDITION_HANDLING=1',
            '/DNT_INST=0', '/DWIN32=100', '/D_NT1X_=100', '/DWINNT=1',
            '/D_WIN32_WINNT=0x0A00', '/DWINVER=0x0A00', '/DNTDDI_VERSION=0x0A000008',
            '/DPOOL_NX_OPTIN=1', '/D_USE_DECLSPECS_FOR_SAL=0',
            '/imsvc', "$kitInc\km",
            '/imsvc', "$kitInc\km\crt",
            '/imsvc', "$kitInc\shared"
        )
        $objs = @()
        foreach ($srcFile in (Get-ChildItem (Join-Path $audioDir 'src') -Filter '*.c' -File)) {
            $objPath = Join-Path $audioObjDir ($srcFile.BaseName + '.obj')
            & $clangCl @commonFlags $srcFile.FullName "/Fo$objPath"
            if ($LASTEXITCODE -ne 0) { throw "clang-cl failed on $($srcFile.Name)" }
            $objs += $objPath
        }
        foreach ($srcFile in (Get-ChildItem (Join-Path $audioDir 'src') -Filter '*.cpp' -File)) {
            $objPath = Join-Path $audioObjDir ($srcFile.BaseName + '.obj')
            & $clangCl @commonFlags /TP /EHs-c- /GR- $srcFile.FullName "/Fo$objPath"
            if ($LASTEXITCODE -ne 0) { throw "clang-cl failed on $($srcFile.Name)" }
            $objs += $objPath
        }

        $audioSys = Join-Path $audioDir 'pipa-audio.sys'
        $linkLibs = @(
            'ntoskrnl.lib', 'hal.lib', 'portcls.lib', 'stdunk.lib',
            'ks.lib', 'ksguid.lib', 'ntstrsafe.lib', 'libcntpr.lib',
            'bufferoverflowfastfailk.lib'
        )
        $linkLibPaths = @("/libpath:$kmLib")
        $noCfgLib = $null
        $kmNoCfg = Join-Path $kmLib 'no_cfg_support.lib'
        if (Test-Path $kmNoCfg) {
            $noCfgLib = Get-Item $kmNoCfg
        } else {
            $noCfgLib = Get-ChildItem $kitsRoot\Lib -Recurse -Filter 'no_cfg_support.lib' -File -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -match '\\km\\arm64\\' } | Select-Object -First 1
        }
        if (-not $noCfgLib) {
            $noCfgLib = Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -Recurse -Filter 'no_cfg_support.lib' -File -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -match '\\arm64\\' } | Select-Object -First 1
        }
        if ($noCfgLib) {
            $linkLibPaths += "/libpath:$($noCfgLib.DirectoryName)"
            $linkLibs += 'no_cfg_support.lib'
            Write-Host "Using no_cfg_support.lib from $($noCfgLib.DirectoryName)"
        }

        $linkArgs = @(
            '/nologo', '/driver', '/subsystem:native,10.00', '/entry:GsDriverEntry',
            '/machine:arm64', '/nodefaultlib', '/incremental:no', '/release',
            '/opt:ref', '/opt:icf', '/tsaware:no',
            '/merge:.impcall=.rdata',
            '/section:.text,ERP', '/section:.rdata,RP', '/section:.data,RWP', '/section:.pdata,RP'
        )
        if ($noCfgLib) {
            $linkArgs += '/include:_load_config_used'
        }
        $linkArgs += $linkLibPaths
        $linkArgs += "/out:$audioSys"
        $linkArgs += $linkLibs
        $linkArgs += $objs

        & $lldLink @linkArgs
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $audioSys)) {
            throw "lld-link failed for pipa-audio.sys"
        }

        Invoke-SignFile -FilePath $audioSys -Thumbprint $thumbprint

        $audioTemplate = Join-Path $audioDir 'pkg\pipa-audio.inx'
        if (-not (Test-Path $audioTemplate)) { $audioTemplate = Join-Path $audioDir 'pkg\pipa-audio.inf' }
        $audioInf = Join-Path $audioDir 'pipa-audio.inf'
        Copy-Item $audioTemplate $audioInf -Force
        Set-InfDriverVer -Path $audioInf
        New-SignedCatalog -DriverDir $audioDir -InfName 'pipa-audio.inf' -PayloadFiles @('pipa-audio.sys') -CatName 'pipa-audio.cat' -Thumbprint $thumbprint
    } finally {
        Remove-Item $audioObjDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # 3b. Build pipachg, pipadvfs, and pipasensors (dby-sensors) using clang-cl + lld-link against WDK
    $clangBaseArgs = @(
        '--target=aarch64-pc-windows-msvc',
        '/nologo', '/c', '/kernel', '/O2', '/Oy-', '/GS-', '/Gy', '/Zp8', '/W3',
        '-Wno-microsoft-anon-tag', '-Wno-pragma-pack', '-Wno-ignored-pragma-intrinsic',
        '-Wno-unknown-pragmas', '-Wno-nonportable-include-path',
        '-Wno-sizeof-array-div', '-Wno-deprecated-declarations', '-Wno-microsoft-cast',
        '-Wno-unused-variable', '-Wno-unused-function',
        '-fms-compatibility-version=19.40',
        '/D_ARM64_', '/DARM64', '/D_WIN64', '/DSTD_CALL', '/DCONDITION_HANDLING=1',
        '/DNT_INST=0', '/DWIN32=100', '/D_NT1X_=100', '/DWINNT=1',
        '/D_WIN32_WINNT=0x0A00', '/DWINVER=0x0A00', '/DNTDDI_VERSION=0x0A000008',
        '/DPOOL_NX_OPTIN=1', '/D_USE_DECLSPECS_FOR_SAL=0'
    )
    $kitIncShared = "$kitsRoot\Include\$wdkVer"
    $kmLibShared = "$kitsRoot\Lib\$wdkVer\km\arm64"
    $noCfgShared = Get-Item (Join-Path $kmLibShared 'no_cfg_support.lib') -ErrorAction SilentlyContinue
    if (-not $noCfgShared) {
        $noCfgShared = Get-ChildItem "$kitsRoot\Lib" -Recurse -Filter 'no_cfg_support.lib' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\km\\arm64\\' } | Select-Object -First 1
    }
    if (-not $noCfgShared) {
        $noCfgShared = Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -Recurse -Filter 'no_cfg_support.lib' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\arm64\\' } | Select-Object -First 1
    }

    foreach ($standalone in @(
        @{ RelDir = 'Drivers\Charging\pipachg'; Src = 'pipachg.c'; Out = 'pipachg.sys' },
        @{ RelDir = 'Drivers\Power\pipadvfs';   Src = 'pipadvfs.c'; Out = 'pipadvfs.sys' }
    )) {
        Write-Host "`n=== Building $($standalone.Out) ($($standalone.RelDir)) ===" -ForegroundColor Cyan
        $sDir = Join-Path $RepoRoot $standalone.RelDir
        $sObjDir = Join-Path ([IO.Path]::GetTempPath()) ("pipa_clang_obj_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $sObjDir -Force | Out-Null
        try {
            $objFile = Join-Path $sObjDir 'drv.obj'
            $cArgs = $clangBaseArgs + @(
                '/imsvc', "$kitIncShared\km",
                '/imsvc', "$kitIncShared\km\crt",
                '/imsvc', "$kitIncShared\shared",
                (Join-Path $sDir $standalone.Src),
                "/Fo$objFile"
            )
            & $clangCl @cArgs
            if ($LASTEXITCODE -ne 0) { throw "clang-cl failed for $($standalone.Src)" }

            $outSys = Join-Path $sDir $standalone.Out
            $lLibPaths = @("/libpath:$kmLibShared")
            $lLibs = @('ntoskrnl.lib', 'hal.lib', 'ntstrsafe.lib', 'libcntpr.lib', 'bufferoverflowfastfailk.lib')
            $lArgs = @(
                '/nologo', '/driver', '/subsystem:native,10.00', '/entry:DriverEntry',
                '/machine:arm64', '/nodefaultlib', '/incremental:no', '/release',
                '/opt:ref', '/opt:icf', '/tsaware:no',
                '/merge:.impcall=.rdata',
                '/section:.text,ERP', '/section:.rdata,RP', '/section:.data,RWP', '/section:.pdata,RP'
            )
            if ($noCfgShared) {
                $lLibPaths += "/libpath:$($noCfgShared.DirectoryName)"
                $lLibs += 'no_cfg_support.lib'
                $lArgs += '/include:_load_config_used'
            }
            $lArgs += $lLibPaths + @("/out:$outSys") + $lLibs + @($objFile)
            & $lldLink @lArgs
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path $outSys)) {
                throw "lld-link failed for $($standalone.Out)"
            }
            Invoke-SignFile -FilePath $outSys -Thumbprint $thumbprint
        } finally {
            Remove-Item $sObjDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host "`n=== Building pipasensors / dby-sensors (Drivers/Sensors/pipasensors) ===" -ForegroundColor Cyan
    $snsDir = Join-Path $RepoRoot 'Drivers\Sensors\pipasensors'
    $snsObjDir = Join-Path ([IO.Path]::GetTempPath()) ("pipa_sns_obj_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $snsObjDir -Force | Out-Null
    try {
        $kmdfIncRoot = "$kitsRoot\Include\wdf\kmdf"
        $kmdfLibRoot = "$kitsRoot\Lib\wdf\kmdf\arm64"
        $kmdfVer = $null
        if ((Test-Path "$kmdfIncRoot\1.15\wdf.h") -and (Test-Path "$kmdfLibRoot\1.15\wdfdriverentry.lib")) {
            $kmdfVer = '1.15'
        } else {
            $kmdfVer = Get-ChildItem $kmdfIncRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
                (Test-Path (Join-Path $_.FullName 'wdf.h')) -and
                (Test-Path "$kmdfLibRoot\$($_.Name)\wdfdriverentry.lib")
            } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
        }
        if (-not $kmdfVer) { throw "No KMDF ARM64 SDK found under $kmdfIncRoot / $kmdfLibRoot" }
        $kmdfParts = $kmdfVer.Split('.')
        $kmdfMajor = $kmdfParts[0]
        $kmdfMinor = $kmdfParts[1]
        Write-Host "Using KMDF $kmdfVer for dby-sensors"

        $snsFlags = $clangBaseArgs + @(
            "/DKMDF_VERSION_MAJOR=$kmdfMajor",
            "/DKMDF_VERSION_MINOR=$kmdfMinor",
            '/imsvc', "$kmdfIncRoot\$kmdfVer",
            '/imsvc', "$kitIncShared\km",
            '/imsvc', "$kitIncShared\km\crt",
            '/imsvc', "$kitIncShared\shared",
            "/I$snsDir"
        )
        $snsObjs = @()
        foreach ($srcName in @('dby_sensors_main.c', 'dby_slpi.c', 'dby_fastrpc.c', 'dby_qmi_sns.c', 'dby_hid_sns.c', 'smc_raw.c')) {
            $objPath = Join-Path $snsObjDir ([IO.Path]::GetFileNameWithoutExtension($srcName) + '.obj')
            & $clangCl @snsFlags (Join-Path $snsDir $srcName) "/Fo$objPath"
            if ($LASTEXITCODE -ne 0) { throw "clang-cl failed on $srcName" }
            $snsObjs += $objPath
        }

        $snsSys = Join-Path $snsDir 'dby-sensors.sys'
        $snsLibPaths = @("/libpath:$kmLibShared", "/libpath:$kmdfLibRoot\$kmdfVer")
        $snsLibs = @('ntoskrnl.lib', 'hal.lib', 'wdfldr.lib', 'wdfdriverentry.lib', 'vhfkm.lib', 'ntstrsafe.lib', 'libcntpr.lib', 'bufferoverflowfastfailk.lib')
        $snsLinkArgs = @(
            '/nologo', '/driver', '/subsystem:native,10.00', '/entry:FxDriverEntry',
            '/machine:arm64', '/nodefaultlib', '/incremental:no', '/release',
            '/opt:ref', '/opt:icf', '/tsaware:no',
            '/merge:.impcall=.rdata',
            '/section:.text,ERP', '/section:.rdata,RP', '/section:.data,RWP', '/section:.pdata,RP'
        )
        if ($noCfgShared) {
            $snsLibPaths += "/libpath:$($noCfgShared.DirectoryName)"
            $snsLibs += 'no_cfg_support.lib'
            $snsLinkArgs += '/include:_load_config_used'
        }
        $snsLinkArgs += $snsLibPaths + @("/out:$snsSys") + $snsLibs + $snsObjs
        & $lldLink @snsLinkArgs
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $snsSys)) {
            throw "lld-link failed for dby-sensors.sys"
        }

        Invoke-SignFile -FilePath $snsSys -Thumbprint $thumbprint

        $snsTemplate = Join-Path $snsDir 'dby-sensors.inx'
        if (-not (Test-Path $snsTemplate)) { $snsTemplate = Join-Path $snsDir 'dby-sensors.inf' }
        $snsInf = Join-Path $snsDir 'dby-sensors.inf'
        Copy-Item $snsTemplate $snsInf -Force
        Set-InfDriverVer -Path $snsInf
        New-SignedCatalog -DriverDir $snsDir -InfName 'dby-sensors.inf' -PayloadFiles @('dby-sensors.sys') -CatName 'dby-sensors.cat' -Thumbprint $thumbprint
    } finally {
        Remove-Item $snsObjDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # 4. Build and sign pipacam user-mode components (ARM64)
    Write-Host "`n=== Building pipacam user-mode binaries (ARM64) ===" -ForegroundColor Cyan
    $camDir = Join-Path $RepoRoot 'Drivers\Camera\pipacam'
    $tmpUserCmd = Join-Path ([IO.Path]::GetTempPath()) ("pipa_vcam_" + [guid]::NewGuid().ToString('N') + '.cmd')
    $tmpObjDir = Join-Path ([IO.Path]::GetTempPath()) ("pipa_vcam_obj_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpObjDir -Force | Out-Null
    try {
        $cmdBody = @"
@echo off
call "$vsDevCmd" -arch=arm64 -host_arch=amd64 || exit /b 1
pushd "$tmpObjDir" || exit /b 1
cl /nologo /O2 /MD /EHsc /W3 /D_CRT_SECURE_NO_WARNINGS /LD "$camDir\vcam\pipavcam.cpp" /Fe:"$camDir\vcam\pipavcam.dll" /link /MACHINE:ARM64 /IMPLIB:"$tmpObjDir\pipavcam.lib" /EXPORT:DllGetClassObject /EXPORT:DllCanUnloadNow /EXPORT:DllRegisterServer /EXPORT:DllUnregisterServer ole32.lib mfplat.lib mf.lib mfuuid.lib advapi32.lib user32.lib || exit /b 1
cl /nologo /O2 /MD /EHsc /W3 /D_CRT_SECURE_NO_WARNINGS "$camDir\vcam\pipavcam_setup.cpp" /Fe:"$camDir\vcam\pipavcam_setup.exe" /link /SUBSYSTEM:WINDOWS /MACHINE:ARM64 ole32.lib mfplat.lib mfuuid.lib user32.lib || exit /b 1
cl /nologo /O2 /MD /W3 /D_CRT_SECURE_NO_WARNINGS "$camDir\viewer\pipacam_view.c" /Fe:"$camDir\viewer\pipacam_view.exe" /link /SUBSYSTEM:WINDOWS /MACHINE:ARM64 user32.lib gdi32.lib shell32.lib ole32.lib || exit /b 1
cl /nologo /O2 /MD /EHsc /W3 /D_CRT_SECURE_NO_WARNINGS "$camDir\tools\vcamtest.cpp" /Fe:"$camDir\tools\vcamtest.exe" /link /SUBSYSTEM:WINDOWS /MACHINE:ARM64 ole32.lib mfplat.lib mf.lib mfreadwrite.lib mfuuid.lib user32.lib || exit /b 1
popd
"@
        [IO.File]::WriteAllText($tmpUserCmd, $cmdBody, [Text.Encoding]::ASCII)
        & cmd.exe /c "`"$tmpUserCmd`""
        if ($LASTEXITCODE -ne 0) {
            throw "pipacam user-mode ARM64 build failed (exit $LASTEXITCODE)"
        }
    } finally {
        Remove-Item $tmpUserCmd -Force -ErrorAction SilentlyContinue
        Remove-Item $tmpObjDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $userBinaries = @(
        (Join-Path $camDir 'vcam\pipavcam.dll'),
        (Join-Path $camDir 'vcam\pipavcam_setup.exe'),
        (Join-Path $camDir 'viewer\pipacam_view.exe'),
        (Join-Path $camDir 'tools\vcamtest.exe')
    )
    foreach ($ub in $userBinaries) {
        if (-not (Test-Path $ub)) { throw "Missing built user-mode binary: $ub" }
        Invoke-SignFile -FilePath $ub -Thumbprint $thumbprint
    }

    # 5. Verify all signatures
    Write-Host "`n=== Verifying All Signed Outputs ===" -ForegroundColor Cyan
    $signedOutputs = @(
        'Drivers\Audio\pipa-audio\pipa-audio.sys',
        'Drivers\Audio\pipa-audio\pipa-audio.cat',
        'Drivers\Backlight\ktz8866\ktz8866.sys',
        'Drivers\Backlight\ktz8866\ktz8866.cat',
        'Drivers\Battery\pipabatt\pipabatt.sys',
        'Drivers\Battery\pipabatt\pipabatt.cat',
        'Drivers\Bluetooth\pipabt\pipabt.sys',
        'Drivers\Bluetooth\pipabt\pipabt.cat',
        'Drivers\Charging\pipachg\pipachg.sys',
        'Drivers\Camera\pipacam\pipacam.sys',
        'Drivers\Camera\pipacam\pipacam.cat',
        'Drivers\Camera\pipacam\vcam\pipavcam.dll',
        'Drivers\Camera\pipacam\vcam\pipavcam_setup.exe',
        'Drivers\Camera\pipacam\viewer\pipacam_view.exe',
        'Drivers\Camera\pipacam\tools\vcamtest.exe',
        'Drivers\Graphics\pipagpu\pipagpu.sys',
        'Drivers\Power\pipadvfs\pipadvfs.sys',
        'Drivers\Power\pipapwr\pipapwr.sys',
        'Drivers\Power\pipapwr\pipapwr.cat',
        'Drivers\Sensors\pipasensors\dby-sensors.sys',
        'Drivers\Sensors\pipasensors\dby-sensors.cat',
        'Drivers\Touch\nt36532spi\nt36532spi.sys',
        'Drivers\Touch\nt36532spi\nt36532spi.cat',
        'Platform\Drivers\SOC\PEP\qcpep.sys',
        'Platform\Drivers\SOC\PEP\qcpep.cat'
    )

    $infOutputs = @(
        'Drivers\Audio\pipa-audio\pipa-audio.inf',
        'Drivers\Backlight\ktz8866\ktz8866.inf',
        'Drivers\Battery\pipabatt\pipabatt.inf',
        'Drivers\Bluetooth\pipabt\pipabt.inf',
        'Drivers\Camera\pipacam\pipacam.inf',
        'Drivers\Power\pipapwr\pipapwr.inf',
        'Drivers\Sensors\pipasensors\dby-sensors.inf',
        'Drivers\Touch\nt36532spi\nt36532spi.inf',
        'Platform\Drivers\SOC\PEP\qcpep8250.inf'
    )

    foreach ($rel in $signedOutputs) {
        $full = Join-Path $RepoRoot $rel
        if (-not (Test-Path $full) -or (Get-Item $full).Length -eq 0) {
            throw "Missing or empty signed output: $rel"
        }
        $sig = Get-AuthenticodeSignature -FilePath $full
        if ($sig.Status -eq 'HashMismatch' -or $sig.Status -eq 'NotSigned' -or -not $sig.SignerCertificate) {
            throw "Invalid Authenticode signature on $rel (Status=$($sig.Status))"
        }
        if ($sig.SignerCertificate.Thumbprint.ToUpperInvariant() -ne $thumbprint) {
            throw "Thumbprint mismatch on $rel (got $($sig.SignerCertificate.Thumbprint), expected $thumbprint)"
        }
        Write-Host ("  [SIGNED] {0,-48} {1,9:N0} bytes" -f $rel, (Get-Item $full).Length) -ForegroundColor Green
    }

    foreach ($rel in $infOutputs) {
        $full = Join-Path $RepoRoot $rel
        if (-not (Test-Path $full) -or (Get-Item $full).Length -eq 0) {
            throw "Missing or empty INF output: $rel"
        }
        Write-Host ("  [INF]    {0,-48} {1,9:N0} bytes" -f $rel, (Get-Item $full).Length) -ForegroundColor Green
    }

    # 6. Prepare Release ZIP & Repo Overlay
    $distRoot = if ([IO.Path]::IsPathRooted($OutDistDir)) { $OutDistDir } else { Join-Path $RepoRoot $OutDistDir }
    $releaseStage = Join-Path $distRoot 'release-stage'
    $overlayStage = Join-Path $distRoot 'repo-overlay'
    Remove-Item $distRoot -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $releaseStage, $overlayStage -Force | Out-Null

    $allPackageFiles = $signedOutputs + $infOutputs + @(
        'Drivers\Camera\pipacam\vcam\install_virtual_camera.cmd',
        'Drivers\Camera\pipacam\vcam\remove_virtual_camera.cmd',
        'Drivers\Power\pipadvfs\dvfs_mode.cmd',
        'Cert\pipa_test_cert.cer',
        'Cert\pipa_test_cert_ca.reg',
        'Cert\install_cert.cmd'
    )

    if ($IncludeAllSources) {
        foreach ($srcTree in @('Drivers', 'Platform')) {
            $srcPath = Join-Path $RepoRoot $srcTree
            Get-ChildItem $srcPath -Recurse -File | Where-Object {
                $_.FullName -notmatch '\\(ARM64|x64|Debug|Release|\.vs|\.git)\\' -and
                $_.Extension -notin @('.obj', '.pdb', '.tlog', '.log', '.lastbuildstate', '.idb', '.ilk', '.pch', '.exp', '.lib')
            } | ForEach-Object {
                $relPath = $_.FullName.Substring($RepoRoot.Length + 1)
                $dstPath = Join-Path $overlayStage $relPath
                New-Item -ItemType Directory -Path (Split-Path -Parent $dstPath) -Force | Out-Null
                Copy-Item $_.FullName $dstPath -Force
            }
        }
    }

    $shaLines = @()
    foreach ($rel in ($allPackageFiles | Sort-Object)) {
        $src = Join-Path $RepoRoot $rel
        foreach ($stageRoot in @($releaseStage, $overlayStage)) {
            $dst = Join-Path $stageRoot $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
            Copy-Item $src $dst -Force
        }
        $h = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant()
        $shaLines += ("$h  " + ($rel -replace '\\', '/'))
    }

    # Also include UPSTREAM_SYNC.txt if present in repo overlay
    $syncFile = Join-Path $RepoRoot 'UPSTREAM_SYNC.txt'
    if (Test-Path $syncFile) {
        Copy-Item $syncFile (Join-Path $overlayStage 'UPSTREAM_SYNC.txt') -Force
    }

    $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (-not (Test-Path $tarExe)) { $tarExe = 'tar' }
    $overlayTar = Join-Path $distRoot 'repo-overlay.tar'
    & $tarExe -C $overlayStage -cf $overlayTar .
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $overlayTar)) {
        throw "Failed to create repo-overlay.tar"
    }

    [IO.File]::WriteAllLines((Join-Path $releaseStage 'SHA256SUMS.txt'), $shaLines, [Text.UTF8Encoding]::new($false))
    $buildInfo = @(
        "Target: Xiaomi Pad 6 (pipa / SM8250-AC) Windows 11 ARM64",
        "DriverVer: $driverVer",
        "WDK: $wdkVer",
        "CertThumbprint: $thumbprint",
        "Source: nishant713/woa-pipa-v2"
    )
    [IO.File]::WriteAllLines((Join-Path $releaseStage 'BUILD_INFO.txt'), $buildInfo, [Text.UTF8Encoding]::new($false))

    $zipName = 'pipa-drivers-arm64.zip'
    $zipPath = Join-Path $distRoot $zipName
    Compress-Archive -Path "$releaseStage\*" -DestinationPath $zipPath -CompressionLevel Optimal
    $zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    "$zipHash  $zipName" | Set-Content (Join-Path $distRoot "$zipName.sha256") -Encoding ascii

    if ($env:GITHUB_OUTPUT) {
        "thumbprint=$thumbprint" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
        "driver_ver=$driverVer" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
        "zip_sha256=$zipHash" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    }

    Write-Host "`nBuild & Signing Completed! Zip: $zipPath (SHA256: $zipHash)" -ForegroundColor Green
} finally {
    Remove-Item "Cert:\CurrentUser\My\$thumbprint" -DeleteKey -ErrorAction SilentlyContinue
}
