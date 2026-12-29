# Origin of these files

`en_US`, `en_GB` and `TIME_en_US` (`.ambe` and `.indx`) are the voice announcement files of **ircDDBGateway** by Jonathan Naylor G4KLX (https://github.com/g4klx/ircDDBGateway, commit `f5ab9f7`, `Data/`). That project is licensed under GPL-2.0-or-later, and these files are redistributed under the same terms (see `LICENSES/GPL-2.0.txt`).

They contain AMBE 3600x2400 frames produced by a DVSI chip. They are used only by `Lab/dstar/ambe_oracle.c` and `Lab/dstar/xlxd_lab.c` as an independent reference for the D-STAR decoder, and they are not part of the app.
