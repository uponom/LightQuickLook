# Quick Look content types

The registration below describes LightQuickLook 1.5.0. The observed results are a historical research snapshot, not a list of types guaranteed on every Mac.

## Environment and method

Research was run on Apple Silicon, macOS 26.6.1 (25G76), using non-empty files in `Samples/` and:

```sh
mdls -name kMDItemContentType -name kMDItemContentTypeTree "$PWD/Samples/sample.yaml"
```

Run the example from the repository root. If `mdls` cannot find a file that is
present or returns `(null)`, Spotlight metadata may not be available for that
location yet. Repeat with a fresh copy in an indexed folder and test Finder
dispatch directly rather than treating missing metadata as a registration failure.

Results reflected that machine's Launch Services database and installed applications at the time. Dynamic `dyn.*` values are machine-derived and must not be shipped in `QLSupportedContentTypes`.

## Observed results

| Extension | Observed content type | Classification |
|---|---|---|
| `.yaml`, `.yml` | `public.yaml` | stable Apple-declared type |
| `.json` | `public.json` | stable Apple-declared type |
| `.jsonl` | `dyn.ah62d4rv4ge80y65tr30a` | dynamic and unsuitable for registration |
| `.toml` | `public.toml` | stable system-declared type |
| `.ini` | `com.microsoft.ini` | stable system-declared type |
| `.md`, `.markdown` | `net.daringfireball.markdown` | established imported type; conforms to `public.plain-text` here |
| `.sh` | `public.shell-script` | stable Apple type, but broad within the script hierarchy |
| `.bash` | `public.bash-script` | stable Apple type, conforms to `public.shell-script` |
| `.ps1` | `dyn.ah62d4rv4ge81a63v` | dynamic and unsuitable for registration |
| `.psm1` | `dyn.ah62d4rv4ge81a65rge` | dynamic and unsuitable for registration |
| `.psd1` | `dyn.ah62d4rv4ge81a65ege` | dynamic and unsuitable for registration |
| `.tf` | `dyn.ah62d4rv4ge81k3u` | dynamic and unsuitable for registration |
| `.tfvars` | `dyn.ah62d4rv4ge81k3x0qf3hg` | dynamic and unsuitable for registration |
| `.hcl` | `dyn.ah62d4rv4ge80u25q` | dynamic and unsuitable for registration |

## Registration decision

The host does not import or claim Markdown. `.md` and `.markdown` are intentionally left to dedicated extensions such as Markdown Preview.

The [host Info.plist](../LightQuickLook/Info.plist) exports the application-owned narrow types:

- `io.github.uponom.lightquicklook.powershell-source` → `.ps1`, `.psm1`, `.psd1`, conforms to `public.source-code`;
- `io.github.uponom.lightquicklook.hcl-source` → `.tf`, `.tfvars`, `.hcl`, conforms to `public.source-code`;
- `io.github.uponom.lightquicklook.json-lines` → `.jsonl`, conforms to `public.json` and reuses the JSON lexer;
- `io.github.uponom.lightquicklook.terraform-state` → `.tfstate`, conforms to `public.json` and reuses the JSON lexer.

TOML and INI need no application-owned declaration: Uniform Type Identifiers resolves them to the stable declared types `public.toml` and `com.microsoft.ini` on macOS 26.

The [preview Info.plist](../LightQuickLookPreview/Info.plist) registers exactly:

```text
public.yaml
public.json
public.toml
com.microsoft.ini
public.shell-script
public.bash-script
io.github.uponom.lightquicklook.powershell-source
io.github.uponom.lightquicklook.hcl-source
io.github.uponom.lightquicklook.json-lines
io.github.uponom.lightquicklook.terraform-state
```

It does not register `public.data`, `public.item`, `public.content`, `public.text`, `public.plain-text`, or `public.source-code`.

## The `.sh` compromise

On this system `.sh` resolves to `public.shell-script`; a custom imported extension-only type does not appear in that type's conformance tree and therefore cannot reliably receive Finder dispatch. Registering `public.shell-script` is necessary to support `.sh`.

This is broader than Bash. Empirical checks show these types also conform to `public.shell-script`:

- `.rb` → `public.ruby-script`;
- `.pl` → `public.perl-script`;
- `.php` → `public.php-script`;
- `.zsh` → `public.zsh-script`.

Consequently LightQuickLook may be offered as a handler for those scripts. Finder dispatch and lexer selection are separate: an unrecognized suffix falls back to plain text unless the prefix matches the Bash shebang heuristic. The application does not advertise these suffixes as supported formats and never executes source. Recheck dispatch after installation because competing preview providers can affect precedence.

## Verification on a Mac

Run the [diagnostic script](../Scripts/diagnose-quicklook.sh) from the repository root against the installed app, not a copy on a mounted DMG:

```sh
Scripts/diagnose-quicklook.sh /Applications/LightQuickLook.app
pluginkit -m -A -D -v -i io.github.uponom.LightQuickLook.Preview
```

Confirm that the elected extension path is inside `/Applications/LightQuickLook.app`, then open a supported [sample](../Samples/README.md) with Space in Finder. For an isolated Dev provider, use the [switch scripts](../README.md#switch-between-production-and-development-previews) and check `io.github.uponom.LightQuickLook.Dev.Preview` instead.

During earlier registration checks, fresh files resolved as follows:

- `.yaml` → `public.yaml`;
- `.json` → `public.json`;
- `.jsonl` → `io.github.uponom.lightquicklook.json-lines`;
- `.tfstate` → `io.github.uponom.lightquicklook.terraform-state`;
- `.toml` → `public.toml`;
- `.ini` → `com.microsoft.ini`;
- `.sh` → `public.shell-script`;
- `.ps1` → `io.github.uponom.lightquicklook.powershell-source`;
- `.tf` → `io.github.uponom.lightquicklook.hcl-source`.

Earlier Finder checks verified YAML and JSON previews. For the 1.5.0 release, large multiline and minified JSON were checked in a temporary Dev provider, and opening and scrolling a large multiline JSON was checked again with the installed production provider. Existing files can retain cached `dyn.*` Spotlight metadata; use a fresh sample to distinguish cached metadata from registration and test actual Finder dispatch separately.
