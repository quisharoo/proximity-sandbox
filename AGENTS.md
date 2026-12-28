# Don't Wake It

The game is in `web/`. The Godot files in the other folders are an earlier prototype: leave them alone unless asked.

- **What it's for:** a round is short, easy to start from a link, and fun for just two people talking. Prefer changes that help that.
- **Where things go:** `web/README.md` lists what each file does. Rules live in `web/server/round.js`, which has no networking or drawing in it.
- **The server decides.** Answers, catches and winning are worked out there. Never send the page which answer is right.
- **Phones count.** Everything must work with two thumbs as well as a keyboard. No downloads or build step.
- **Before pushing:** run `npm test` in `web/`. For anything on the page or in the voice code, also run `npm run test:browser` and look at the pictures in `web/test-output/`. Its first run needs `npx playwright install chromium`.
- **Two people work here.** Start with `git pull`. Make each change on its own branch, keep it small, and open a pull request. `main` goes live by itself.
- **The repo is public.** No passwords, keys, addresses or personal details.
