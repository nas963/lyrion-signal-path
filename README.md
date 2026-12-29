# Signal Path for Lyrion Music Server

Shows in [Material Skin](https://github.com/CDrummond/lms-material) what happens to the sound on its way from the file to the DAC, step by step, with one verdict on the quality. Inspired by the signal path in Roon.

**Discussion and support:** [Lyrion forum thread](https://forums.lyrion.org/forum/user-forums/3rd-party-software/1848363-announce-signal-path-from-the-file-to-the-dac-step-by-step-in-material-skin) · Bug reports: [GitHub issues](https://github.com/nas963/lyrion-signal-path/issues)

A coloured mark at the end of the format line on the large Now Playing page opens the path:

![The mark at the end of the format line](docs/mark.png)

<img src="docs/signal-path.png" width="480" alt="The signal path of a track">

An example with a high-resolution file:

```
File         FLAC 24 bit / 192 kHz
Lyrion       passed on unchanged
SqueezeDSP   Room EQ -> FLAC 24 bit / 96 kHz
             ! The sample rate goes down: 192 kHz becomes 96 kHz.
Living room  SqueezeLite, ReplayGain off, volume 82% (digital)
DAC          32 bit / 96 kHz (measured)
```

| Verdict | Colour | Meaning |
|---|---|---|
| Lossless | purple | the samples pass unchanged; packing them again (APE to FLAC) is no change |
| Processed | blue | something changes them: DSP, ReplayGain, digital volume below 100%, a lower rate or fewer bits, DSD to PCM |
| Lossy | yellow | the source or a step is lossy |
| Unknown | grey | it cannot be told |

It is read-only: it changes no setting and no sound.

## Install

In Lyrion, go to Settings > Manage Plugins and add this repository at the bottom of the page:

```
https://nas963.github.io/lyrion-signal-path/repo.xml
```

Enable **Signal Path**, restart Lyrion and reload Material Skin once (a page that was already open does not have the mark yet). There is nothing to set up.

It needs Material Skin. Material 6.5.1 and newer loads the script from the plugin; for an older version the plugin adds a small marked block to `<prefs>/material-skin/custom.js` and leaves the rest of that file alone. Tested with Lyrion 9.1 on Linux and Material 6.5.2. macOS has not been tried, and Windows is not supported.

## What it looks at

- **Lyrion:** the file or stream, and the convert rule in use.
- **SqueezeDSP:** whether the track goes through it, and which of its parts are on ([Room EQ](https://github.com/nas963/lyrion-roomeq-plugin) included).
- **Bridges:** CastBridge, UPnPBridge and RaopBridge, from their settings files. RaopBridge has not been tried on a real device.
- **The player:** Lyrion's ReplayGain and the digital volume, which the player applies after SqueezeDSP. For a bridge, ReplayGain is shown at the bridge.
- **The DAC:** for a Squeezelite on the same Linux machine that opens its card directly (`-o hw:...`), the format and rate ALSA really has open. For other players the path ends at the player.

## Limits

- What a device does inside (an amplifier's own DSP, a Chromecast group) cannot be seen.
- The mark is on the large Now Playing page only, not in the bar at the bottom of the screen.
- Synchronized players and UPnPBridge have not been tried on real devices yet.

## CLI

`["<player id>", ["signalpath", "get"]]` gives `path`: `quality`, `label` and `steps` (`title`, `text`, `quality`, `warnings`, `notes`), in the language of Lyrion.

## Development

`tools/run-tests.sh` runs the Perl and node tests; no Lyrion is needed.

## Credits

The reading of SqueezeDSP, the bridges and Lyrion's convert rules is based on the signal chain of [WaveformTigo](https://github.com/theo421/lyrion-waveform-tigo) by Tigo, who offered it for use. Thank you!

## License

GPL-2.0, see [LICENSE](LICENSE).
