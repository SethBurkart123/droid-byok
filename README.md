# droid-byok

Patch Droid so its BYOK provider-mismatch warning is no longer injected into model-visible chat context.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/SethBurkart123/droid-byok/main/install.sh | bash
```

## Use

```sh
droid-byok status
droid-byok patch
droid-byok restore --latest
droid-byok uninstall
```

## Notes

- On macOS, patch and restore will ad-hoc re-sign the `droid` binary automatically.
- By default the tool targets `~/.local/bin/droid`.
- Installed files live under `${XDG_DATA_HOME:-~/.local/share}/droid-byok`.
