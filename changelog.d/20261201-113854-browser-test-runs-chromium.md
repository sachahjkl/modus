type: Fixed

**A browser test that runs a browser.** The test part browser_machine boots the Web Console in headless Chromium, which its Nix derivation and the development shell now give, and it fails when no Chromium is found. Before, it passed without a browser.
