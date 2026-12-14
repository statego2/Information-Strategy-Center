# Information & Strategy Center

Hybrid Information + Strategy workspace. Early browser prototype, not yet a packaged native macOS app.

## Run on macOS

```sh
git clone https://github.com/statego2/Information-Strategy-Center.git
cd Information-Strategy-Center
python3 -m http.server 8765 --bind 127.0.0.1
```

Open http://127.0.0.1:8765 in Safari or Chrome. Keep the same browser and port for local storage. Export JSON backups regularly. Example cards are fictional; clear them to start.

## Acceptance checks

1. Create an information card and a strategy card.
2. Link the strategy card to the information card through its editor.
3. Edit or move the information card; the strategy card should show Review needed.
4. Reload and verify persistence.
5. Export JSON, then import it and verify the cards and links.

Default columns are provisional. No cloud synchronization or analytics. Do not commit exported personal workspaces to the public repository.

Future: native macOS packaging, validation through daily use, then optional Personal OS and physical workspace integration.
