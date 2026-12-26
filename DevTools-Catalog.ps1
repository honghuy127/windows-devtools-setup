#Requires -Version 5.1
# Shared component names and winget package IDs used for installation and removal. Versions are resolved from WinGet at run time.
$DevToolsComponentLabels = [ordered]@{
    Development = 'Development tools (Git, Node.js, VS Code, FFmpeg, CMake, Ninja, rg, jq, gh)'
    Documents = 'Office, PDF and OCR system tools (LibreOffice, Pandoc, Tesseract)'
    AgentEnv = 'Shared Python agent environment and Chromium'
    AgentInstructions = 'Shared instructions for Claude Code, Codex and Antigravity'
    Claude = 'Claude desktop app (includes Cowork)'
    Codex = 'Codex desktop app'
    AntigravityCLI = 'Antigravity CLI (agy)'
    AntigravityApp = 'Antigravity desktop app'
    BuildTools = 'Visual Studio C++ Build Tools (optional, large download)'
}

$DevToolsWinget = @{
    Development = @(
        'Git.Git', 'OpenJS.NodeJS.LTS', 'Gyan.FFmpeg', 'Kitware.CMake', 'Ninja-build.Ninja',
        'BurntSushi.ripgrep.MSVC', 'jqlang.jq', 'GitHub.cli', 'Microsoft.VisualStudioCode'
    )
    Documents = @('TheDocumentFoundation.LibreOffice', 'JohnMacFarlane.Pandoc', 'tesseract-ocr.tesseract')
    AntigravityCLI = @('Google.AntigravityCLI')
}
$DevToolsBuildToolsId = 'Microsoft.VisualStudio.BuildTools'
