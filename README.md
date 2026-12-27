# Channel Watch

An Omarchy bar widget for the few YouTube channels you never want to miss. A badge counts
new videos; click the icon to see them, click a video to open it in the default browser,
and clear it when you are done. Nothing is cleared automatically.

- **Add a channel:** Channels tab, then paste an `@handle`, channel link or video link.
- **What counts as new:** videos published after you added the channel. Shorts are off by
  default and can be turned on per channel.
- **Keys:** `Tab` switch tab, `Enter` open, `m` clear, `M` clear all, `r` check now,
  `/` add, `s` Shorts, `x` remove channel, `Esc` close.
- **Hotkey:** bind `omarchy-shell tech.hespe.channelwatch toggle`.

## Network use

No account or API key. Every 30 minutes it reads each channel's public feed from
www.youtube.com; "Auto-check" in the Channels tab turns that off. Opening the panel also
checks if the last check is over 10 minutes old. Adding a channel by name loads its
YouTube page once, and thumbnails come from i.ytimg.com.

## Files

Everything is stored in `~/.local/share/channelwatch/`. To uninstall, run
`omarchy plugin remove tech.hespe.channelwatch` and delete that folder.

## Tests

`python3 -B -m unittest discover -s tests`
