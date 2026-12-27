# Channel Watch

An Omarchy bar widget for the few YouTube channels you never want to miss. A badge counts
new videos; click the icon to see them, click a video to open it in the default browser,
and clear it when you are done. Nothing is cleared automatically.

![The Channel Watch panel listing new videos](preview.png)

## Install

    omarchy plugin add https://github.com/Hesp002/omarchy-channelwatch.git --enable

This needs Omarchy 4 or later with its Quickshell bar, plus Python 3 (standard library only).
Omarchy asks you to confirm, then where on the bar to put it. To move it later:

    omarchy bar move tech.hespe.channelwatch --section right

Update with `omarchy plugin update tech.hespe.channelwatch`, then `omarchy restart shell`.

## Use

- **Add a channel:** Channels tab, then paste an `@handle`, channel link or video link.
- **What counts as new:** videos published after you added the channel. Shorts are off by
  default and can be turned on per channel.
- **Keys:** `Tab` switch tab, `Enter` open, `m` clear, `M` clear all, `r` check now,
  `/` add, `s` Shorts, `x` remove channel, `i` check interval, `Esc` close.
- **Hotkey:** bind `omarchy-shell tech.hespe.channelwatch toggle`.

## Network use

No account or API key. Every 30 minutes it reads each channel's public feed from
www.youtube.com. "Check for new videos" in the Channels tab changes that to 1, 2, 6, 12
or 24 hours, or turns it off. A check that fails, for example while offline, is tried
again after 30 minutes. Opening the panel also
checks if the last check is over 10 minutes old. Adding a channel by name loads its
YouTube page once, and thumbnails come from i.ytimg.com.

## Uninstall

    omarchy plugin remove tech.hespe.channelwatch

Your channel list is stored in `~/.local/share/channelwatch/`; delete that folder too if
you don't want to keep it.

## Tests

`python3 -B -m unittest discover -s tests`
