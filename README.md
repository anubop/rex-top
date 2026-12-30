# rex-top

A system monitor block for [Rex](https://www.superlogical.com/rex/docs). One
pane shows every machine you use Rex on. Click a resource to see which
programs are using it.

![Four machines in one pane, each with a bar for CPU, memory, GPU, VRAM, disk and network](docs/machines.png)

- **All your machines.** rex-top finds the hosts that Rex already knows and
  reads them through Rex. There is no port to open and no agent to run.
- **What happened.** Each machine has an overview with the recent history of
  everything, on one time line.
- **What is using it.** CPU, memory, GPU, disk and network each have a page
  with the programs behind them.
- **Any size.** In a narrow or a short pane, everything moves closer to fit.
- **Your theme.** rex-top uses your theme's own colors, in light and dark.
- **Linux, macOS and Windows.** NVIDIA, AMD, Intel and Apple graphics.
- **Read only.** rex-top installs nothing, writes no files, needs no
  administrator, and stops reading when you close the last block.

| | |
| --- | --- |
| ![The overview of one machine, with a graph for each resource](docs/overview.png) | ![The same machines in a narrow pane](docs/narrow.png) |
| ![The CPU page, with one program opened into its processes](docs/cpu.png) | ![The GPU page of another machine](docs/gpu.png) |
| ![The disk page](docs/disk.png) | ![The network page in a light theme](docs/network.png) |

The pictures show made-up machines.

## Install

rex-top needs Rex Server 1.1 or later, on every machine you want to see. Blocks
like this one are still experimental in Rex, so an update may break it.

With [Amber](https://github.com/rawnly/amber), add this to its list of
plugins:

```lua
{ "anubop/rex-top", main = "rex_top" }
```

Or clone the repository:

```sh
git clone https://github.com/anubop/rex-top ~/.config/rex/rex-top
```

Then add this to `~/.config/rex/init.lua`, or to `%APPDATA%\rex\init.lua` with
your own path on Windows:

```lua
local top = os.getenv("HOME") .. "/.config/rex/rex-top/lua/"
package.path = package.path .. ";" .. top .. "?.lua;"
  .. top .. "?/init.lua"
require("rex_top").setup()
```

Run `rex config reload` on that machine, and open the block with **Open
rex-top** in the command palette, or with:

```sh
rex block new anubop.top.monitor
```

To give it a key:

```lua
rex.bind("cmd+shift+m", "top")
```

## Use

The arrow keys and `Enter` are all you need. Shading shows where you are.

| Key | Mouse | What it does |
| --- | --- | --- |
| `↑` `↓` | Scroll | Move through the resources of every machine. On a page, move between the machines, the pages, and the programs or graphs |
| `←` `→` | Click a name | Go to the next machine. On a page, go to the next page, or from the machines to the next machine |
| `Enter` | Click | Open a machine, a resource or a program. At the top of a page, go back |
| `Backspace` `Esc` | Click **All** | Go to the main page |
| `s` | Click a heading | Sort by another column |
| `Space` | | Pause |
| `r` | | Try again to reach machines that failed |

`↑` from the top of a page also goes to the main page, and so does `←` from the
first machine. `h`, `j`, `k` and `l` work like the arrow keys. With one
machine, its overview is the main page.

The bars on the main page show how full something is right now: green, yellow
from 75%, and red from 90%. A network has no "full", so its bar stays green
and grows by a sixth for every tenfold, from 1 KB to 1 GB a second. A graphics
card with its own memory gets a bar for its VRAM too.

## Options

Pass any of these to `setup()`. These are the defaults:

```lua
require("rex_top").setup{
  interval = 2,   -- seconds between readings
  hosts = true,   -- false for none, or a list such as { "studio", "attic" }
  resources = { "cpu", "memory", "gpu", "disk", "network" },
  nvidia = true,  -- false never runs nvidia-smi
  warn_at = 75,   -- percent from which a resource gets the warning color
  alert_at = 90,  -- and from which it gets the alert color
  colors = {
    normal = "green", warning = "yellow", alert = "red",
    track = { light = "#e4e6ea", dark = 236 },  -- the shading
  },
}
```

A color can also be a number from 0 to 255, `"#rrggbb"`, or
`{ light = …, dark = … }`.

## For scripts and agents

```sh
rex block call -b BLOCK read
rex block call -b BLOCK read '{"resource":"memory"}'
rex block call -b BLOCK read_all
```

`read` returns this machine as JSON, with the programs behind a resource.
`read_all` returns every machine.

## What each system tells

| | Linux | macOS | Windows |
| --- | --- | --- | --- |
| CPU and memory | Every program | Every program | CPU only for programs you may open |
| GPU | AMD, Intel and NVIDIA | Apple | Every make |
| Programs on the GPU | Yours, and NVIDIA's compute programs | Every program | Programs you may open |
| Programs on the disk | Yours | Yours | Yours, and all their reads and writes, not only the disk's |
| Programs on the network | Yours, over TCP | Every program | How many connections, not how much |

CPU is a share of the whole machine, so 100% means that every core is busy.
In WSL, Linux can't tell which programs use the GPU.

If a host says "rex-top isn't installed there", install it on that host too.

rex-top starts no sessions. To read a host, it runs `rex do` on this machine,
connected to that host, and keeps one hidden block, a probe, in a session that
is already open there. Both end when you close rex-top. A host without any
session says "no session is open there" until you open one.

## Develop

```sh
lua5.1 test/reading_test.lua         # needs Lua 5.1 or LuaJIT
lua5.1 test/screen_test.lua
LUA=lua5.1 sh test/samplers.sh       # reads this Linux or macOS machine
pwsh test/samplers.ps1               # reads this Windows machine
```

| File | What it has |
| --- | --- |
| `lua/rex_top/init.lua` | `setup()` and the options |
| `lua/rex_top/block.lua` | The block types, keys and mouse |
| `lua/rex_top/view.lua` | Everything on screen |
| `lua/rex_top/layout.lua` | How it fits into the pane |
| `lua/rex_top/cursor.lua` | Where the arrow keys lead |
| `lua/rex_top/machine.lua` | This machine's readings |
| `lua/rex_top/others.lua` | Readings from your other hosts |
| `lua/rex_top/remote.lua` | What `rex do` runs to read one of them |
| `lua/rex_top/held.lua` | Keeps the commands running |
| `lua/rex_top/samplers/` | The commands that read each system |
| `test/demo/` | Made-up machines, for the pictures above |

rex-top is not made by Superlogical. It was written with Claude Code.

## License

[MIT](LICENSE)
