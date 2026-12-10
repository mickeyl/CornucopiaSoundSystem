# Third-Party Notices

CornucopiaSoundSystem contains code from other projects. Their notices follow.

## libresidfp

The SID chip emulation in `Sources/CResidfp/libresidfp` is libresidfp 1.3.0
(https://github.com/libsidplayfp/libresidfp, tag `v1.3.0`, commit
`5393471a02a505ff43aa710148b2d35289b72c31`), copied without change. What this
project adds around it is listed in `Sources/CResidfp/VENDORING.md`.

```text
Authors of reSIDfp.

Dag Lem: Designed and programmed complete emulation engine.
Antti S. Lankila: Distortion simulation and calculation of combined waveforms
Ken Händel: source code conversion to Java
Leandro Nini: port back to c++, merge with reSID 1.0, further improvements
```

libresidfp is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License as published by the Free Software
Foundation; either version 2 of the License, or (at your option) any later
version. CornucopiaSoundSystem uses it under version 3. The text of version 2
is in `Sources/CResidfp/libresidfp/COPYING`, the text of version 3 in
`LICENSE`.

The two projects below are ported under the MIT License.

## NostalgicPlayer

The Hippel importer (`Sources/PaulincheIO/Hippel*.swift`) ports the module
layout and replay logic of the Hippel player in NostalgicPlayer by Thomas
Neumann (https://github.com/neumatho/NostalgicPlayer).

```text
MIT License

Copyright (c) 2023 Thomas Neumann

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## TFMXreplay

The TFMX importer (`Sources/PaulincheIO/TFMX*.swift`) and the synthetic test
songs in `Tests/PaulincheIOTests/TFMXTestSongs.swift` port TFMXreplay by James
Chapman (https://github.com/jfchapman/tfmx-replay).

```text
MIT License

Copyright (c) 2026 James Chapman

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
