---
name: update-all
description: Update global machine-managed tools.
disable-model-invocation: true
---

Run these global updates, continuing after failures:

```sh
brew update && brew upgrade --yes
bun upgrade
bun update -g
bun pm untrusted -g
(cd "$HOME/Dotfiles" && bunx skills update -p -y)
rustup update
uv python upgrade
curl -fsSL https://cua.ai/driver/install.sh | bash
```

Do not update apps or project dependencies. Report results and failures.
