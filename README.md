# Echo

Grab the orb. Every run you make comes back.

A one-thumb arcade game where each run you complete returns as an "echo" that replays your exact path. Touch one and it's over.

**Modes:** Classic · Blackout (play in the dark, pulse to see) · Daily Echo (same orbs for everyone, one official run a day)

## What's in this repo

| Path | What it is |
|---|---|
| `index.html` | The whole game (graphics, sound, menus, online features) |
| `sw.js` | Offline cache, so the game opens without internet |
| `.nojekyll` | Tells GitHub Pages to serve files as-is |
| `supabase/functions/submit-score/` | Server-side score check (already deployed) |
| `supabase/migrations/` | Database tables and security rules (already applied) |

## Online features (Supabase project `echo`)

- Players start as guests instantly, then can link Google or an email to keep their progress.
- Every score goes through `submit-score`, which rejects impossible runs (under 0.5 s per echo), limits players to 10 runs a minute, and allows one official Daily Echo per day.
- Leaderboards show nicknames and optional country flags.
- Progress (unlocks, best scores, streaks, settings) is saved to the account.

The key in `index.html` is Supabase's **publishable** key, which is meant to be public. The secret service key is never in this repo.

## Placeholders

- **Avatar:** the profile shows the player's initial until avatars are designed.
- **Seasonal packs:** "coming soon" card in the Locker.

- **Vibration:** not added yet.

## Nickname filter

Nicknames are checked against the `blocked_words` table (English + Turkish), filled from
[List of Dirty, Naughty, Obscene and Otherwise Bad Words](https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words)
by LDNOOBW, used under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Words can be added or removed
in the Supabase table editor at any time.
