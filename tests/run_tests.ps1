$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$compiler = Join-Path $projectRoot 'cmenos.exe'
$testFiles = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cm' -File | Sort-Object Name)

if ($testFiles.Count -eq 0) {
    throw "Nenhum arquivo .cm encontrado em '$PSScriptRoot'."
}

Push-Location $projectRoot
try {
    & mingw32-make.exe
    if ($LASTEXITCODE -ne 0) {
        throw "A compilacao falhou (codigo $LASTEXITCODE)."
    }

    if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
        throw "Executavel nao encontrado: '$compiler'."
    }

    $outputDirectory = Join-Path $projectRoot 'outputs'
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    $passed = 0
    $failed = 0

    foreach ($testFile in $testFiles) {
        $expectsFailure = $testFile.BaseName.StartsWith(
            'erro_',
            [System.StringComparison]::OrdinalIgnoreCase
        )
        $testOutputDirectory = Join-Path $outputDirectory $testFile.BaseName
        New-Item -ItemType Directory -Path $testOutputDirectory -Force | Out-Null

        Push-Location $testOutputDirectory
        try {
            $previousErrorActionPreference = $ErrorActionPreference
            try {
                $ErrorActionPreference = 'Continue'
                $output = & $compiler $testFile.FullName 2>&1
                $exitCode = $LASTEXITCODE
            }
            finally {
                $ErrorActionPreference = $previousErrorActionPreference
            }
        }
        finally {
            Pop-Location
        }

        $outputPath = Join-Path $testOutputDirectory 'console.txt'
        $outputLines = @($output | ForEach-Object { $_.ToString() })
        [System.IO.File]::WriteAllLines(
            $outputPath,
            [string[]]$outputLines,
            [System.Text.Encoding]::UTF8
        )

        $testPassed = if ($expectsFailure) { $exitCode -ne 0 } else { $exitCode -eq 0 }
        if ($testPassed) {
            $passed++
            Write-Host "PASS $($testFile.Name) -> outputs\$($testFile.BaseName)\"
        }
        else {
            $failed++
            Write-Host "FAIL $($testFile.Name) (codigo de saida: $exitCode)"
            $outputLines | ForEach-Object { Write-Host $_ }
        }
    }

    Write-Host "`nResultado: $passed aprovados; $failed reprovados."
    if ($failed -gt 0) {
        exit 1
    }
}
finally {
    Pop-Location
}
