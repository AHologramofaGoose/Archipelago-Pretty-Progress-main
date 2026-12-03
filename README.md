# Pretty Progress
Connects to an Archipelago Multiworld Room and displays a progress bar in a transparent window. Intended for streamers.

![Pretty Progress window displaying a progress bar indicating 112/386 completed checks.](images/image_1.png)

## What This Does

This program reads an [Archipelago](https://archipelago.gg/) room's slot progress and cycles through each slot and the total. Slots fade in and out, and the window is transparent for easy addition to a stream layout.

## What This Does Not Do

This program does not play the game or send location checks. For self-hosted servers it connects to each slot with Archipelago's `Tracker` tag to read progress.

## Features

- Customizable progress bar colours
- Option to display slots as `player` names or `game` names
- Option to display both the player and game names
- Pinned selected-slot bar alongside a bar that cycles through the remaining slots and total
- Toggle to show checks as fractions or percentages
- Toggle to hide completed slots
- Settings are saved between launches
- Choose either bundled font or load a custom `.ttf` / `.otf` font
- Native/WebSocket rooms also open a transparent Text Client overlay for checks, hints, and chat (join/leave hidden)

## Usage
Download the latest release for your platform from the [releases page](https://github.com/AHologramofaGoose/Archipelago-Pretty-Progress-main/releases), extract `Pretty_Progress_x.x.x.zip`, and run the executable ensuring it is in the same folder as `Pretty Progress.pck`.

This will launch the `PPLauncher` window, in which you can paste a public Archipelago room URL or a self-hosted server address and configure options. The launcher can be resized.

For a self-hosted Archipelago server, enter its address in `ROOM URL`, for example `192.168.1.20:38281` or `ws://archipelago.example:38281`, and enter a player name from that seed in `SLOT NAME`. That slot stays in the first bar while the second cycles through the other slots and total. The default Archipelago server port is `38281`; it is added automatically when omitted. If the server has a password, enter it in `PASSWORD`. Pretty Progress connects using Archipelago's tracker client tag and opens a read-only tracker connection for each player slot; the server will show these connections as tracking. For public room URLs, `SLOT NAME` is optional; when blank, the first slot is pinned.

![](images/image_2.png)

Click the `CONNECT` button to launch the `Pretty Progress` window that displays the progress bar in a transparent window. For WebSocket/self-hosted servers, a separate transparent `Text Client` overlay also opens for the given slot, showing item checks, hints, and chat (join/leave messages are hidden). To change settings or fix invalid URLs, first close the `Pretty Progress` window. Invalid URLs will prompt an error message.

In OBS, the `Pretty Progress` window can be captured as a Window Capture source, and will be transparent as long as the chosen `Capture Method` supports it. Game works as well with `Allow Transparency` enabled, but you may run into issues with it capturing the launcher window.

## Known Limitations

- Custom font character coverage depends on the selected font.
