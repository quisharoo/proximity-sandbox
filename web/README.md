# Don't Wake It

A quick co-op horror quiz for 2-4 friends, played in a browser on a phone or laptop.
Five questions hang in a dark house, the answers are in other rooms, and something blind hunts by sound.
You only hear each other up close.

## Run it

```bash
npm install && npm start
```

Open http://localhost:8787. Browsers only allow the microphone on `localhost` or an `https` address, so playing with someone else needs hosting with https.

| Setting | For |
|---|---|
| `PORT`, `HOST` | Where to listen. Hosting usually needs `HOST=0.0.0.0` |
| `ICE_SERVERS` | JSON list of STUN/TURN servers. Some networks can't connect voices without a TURN relay |

One process holds all the games in memory, so run a single copy; a restart ends games in progress.

## Where things are

| File | Does |
|---|---|
| `shared/map.js` | The house, distances, collisions and routes, used by server and page |
| `server/round.js` | The rules: answers, noise, the monster, winning. No networking, so it's easy to test |
| `server/questions.js` | The questions. Add a line to add one |
| `server/index.js` | Rooms, messages, and introducing voices to each other |
| `public/voice.js` | Mic loudness and direct voice calls, quieter with distance and walls |
| `public/world.js`, `sound.js`, `main.js` | Drawing, sound effects, menus and controls |

## Test

```bash
npm test
```

```bash
npm run test:browser
```

The first checks the rules and has two bots play a full round. The second opens two browsers, one as a phone, and saves pictures in `test-output/`. Set `BROWSER` to a Chromium program if Playwright hasn't downloaded one.
The browser test uses a tone in place of a microphone, so real mics need trying by hand.
