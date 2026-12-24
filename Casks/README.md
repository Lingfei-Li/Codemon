# Homebrew Cask for Codemon

[`codemon.rb`](codemon.rb) is a ready-to-publish Homebrew Cask pointing to the latest packaged macOS release (`v1.4.1`).

## Option A: Publish as a personal tap (fastest)

1. Create a public GitHub repo named `Lingfei-Li/homebrew-tap`.
2. Copy `Casks/codemon.rb` into `Casks/codemon.rb` in that repo and push.
3. Users can then install Codemon with:

```bash
brew install --cask lingfei-li/tap/codemon
```

## Option B: Submit to official `homebrew/homebrew-cask`

Once Codemon meets Homebrew Cask's notability threshold (e.g., 75+ GitHub stars or 30+ forks/watchers), you can submit `codemon.rb` directly to [`Homebrew/homebrew-cask`](https://github.com/Homebrew/homebrew-cask) so users can install with:

```bash
brew install --cask codemon
```

## Updating for a new release

1. Download the new DMG and compute its SHA-256:
   ```bash
   shasum -a 256 Codemon-vX.Y.dmg
   ```
2. Update `version` and `sha256` in `Casks/codemon.rb`.
3. Validate locally (if Homebrew is installed):
   ```bash
   brew audit --cask --online Casks/codemon.rb
   ```
