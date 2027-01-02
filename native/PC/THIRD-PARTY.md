# Other people's work in the Linux and Windows version

Only what is used today is listed. Add a part here, with its notice, when it is added.

| Part | Used for | Licence | How it is used |
| --- | --- | --- | --- |
| [libpng](https://github.com/pnggroup/libpng) | Reading PNG pictures (Linux) | PNG Reference Library License 2 | The system's own copy, not shipped |
| [libjpeg-turbo](https://github.com/libjpeg-turbo/libjpeg-turbo) | Reading JPEG pictures (Linux) | IJG, BSD-3-Clause and zlib | The system's own copy, not shipped |
| Windows Imaging Component | Reading pictures (Windows) | Part of Windows | Not shipped |
| [SDL](https://github.com/libsdl-org/SDL) 3.4.22 | Window, keyboard and mouse | zlib | Built from source; its library and licence are shipped |
| [Vulkan-Headers](https://github.com/KhronosGroup/Vulkan-Headers) v1.3.296 | Talking to the graphics driver | Apache-2.0 or MIT | Fetched when building, compiled in |
| [Swift](https://github.com/swiftlang/swift) 6.3.3 runtime and Foundation | The language itself | Apache-2.0 with Runtime Library Exception; Foundation brings ICU and others with their own notices | Linked into the Linux program; licence texts (also libdispatch, Foundation, ICU 76.1) ship in `licences/`, listed in `LIBRARIES.txt` |

This software is based in part on the work of the Independent JPEG Group.

Before the first release, ship each shipped part's full licence text beside the game.
