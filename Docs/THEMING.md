# Theming

LightQuickLook ships a fixed palette inspired by Microsoft Visual Studio Code's **Dark 2026** and **Light 2026** themes. Its source of truth is [`VSCode2026Theme.swift`](../LightQuickLookCore/VSCode2026Theme.swift); it does not fetch themes or change when VS Code changes. Upstream references:

- [`2026-dark.json`](https://github.com/microsoft/vscode/blob/main/extensions/theme-defaults/themes/2026-dark.json)
- [`2026-light.json`](https://github.com/microsoft/vscode/blob/main/extensions/theme-defaults/themes/2026-light.json)

**Auto** follows the effective macOS appearance, while **Light** and **Dark** override it. The selected button is shown in bold. The preference persists across previews in local `UserDefaults`; Auto is the default when no valid setting is stored. Switching themes recolors the visible styled text without re-reading the file.

VS Code resolves TextMate scopes, including inherited theme rules. LightQuickLook uses its own lightweight lexers instead, so matching palette colors does not mean matching every VS Code highlight. For example, the PowerShell lexer distinguishes control keywords, type annotations, command names, variables, and variables embedded in strings; `param([string]$Name)`, `Write-Output`, and `"Hello $Name"` do not all receive the same token color.

Operators and punctuation—including HCL `=`, `{`, and `}`—use the full editor foreground (`#BBBEBF` on `#121314` in Dark 2026; `#202020` on `#FFFFFF` in Light 2026). VS Code normally leaves operators at the editor foreground, and this avoids the low contrast caused by the previous macOS tertiary-label color.

Automated tests check all token/background pairs against a 4.5:1 contrast threshold, including punctuation, and exercise live recoloring.
