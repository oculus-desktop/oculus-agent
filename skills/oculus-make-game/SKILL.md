---
name: oculus-make-game
description: Make a game the person can play in Cabinet, the games app of Oculus Desktop. Use when the person wants a game, a toy or something playful made, or wants one of their Cabinet games changed.
---

# Making a game

Games are web pages in a folder of their own under `~/Cabinet`. Cabinet shows them as they appear and plays them with
no network.

## 1. Read the rules

Cabinet ships them. Follow them; they win over anything here.

```sh
flatpak info --show-location com.oculusdesktop.Cabinet
```

The rules are `files/share/com.oculusdesktop.Cabinet/GAME-RULES.md` under that folder. If Cabinet is not installed, ask,
then `flatpak install -y oculus com.oculusdesktop.Cabinet` (ask first). Cabinet opens only while AI is turned on; if it says
AI is off although it is on, close it and open it again.

## 2. Set up

One folder per game, `~/Cabinet/<short-name>/`, with `index.html` and `meta.json`. Look first: never write over a game
that is there. To change one, copy it aside, and ask whether to change it or make a new one. If the folder already has a
`GAME.md`, it says what the person asked for.

Make your own characters, art, levels and music. A game "like" a known one is a new game with the same idea, under its
own name.

## 3. Make it

Start with something that can be played from start to end, then improve it. Check that:

- It says what to do, on screen, in a sentence.
- It can be won or lost, and started again without reloading.
- Keys do not stick when the window loses focus; movement is timed by the clock, not by the frame rate.
- It fits any window size, and sharp on a high-density screen.
- Nothing needs the network.

## 4. Look at it

From this skill's folder:

```sh
./look.sh ~/Cabinet/<short-name>
```

This loads it exactly as Cabinet does, without opening anything on the person's screen. Read the console messages above
the file name (fix every error), then open the picture and check that it looks right. The picture shows the first couple
of seconds: to check a later state, make a copy of the game that starts there, look at the copy, then delete it.

## 5. Hand it over

Tell the person its name, that it is in Cabinet now, and how to play it. Say what you could not check: you have seen it,
not played it.
