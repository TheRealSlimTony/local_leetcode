# local_leetcode

Local-first workflow companion for `kawre/leetcode.nvim`.

`local_leetcode` exports each opened LeetCode problem into a real local folder, lets you run/debug it with your own Python environment, and then syncs only your solution method back into the LeetCode editor buffer.

## What it does

- Creates a per-problem workspace folder like `1-two-sum`
- Exports problem statement and examples to local files
- Generates runnable `solution.py` with auto-asserts from examples (when parsable)
- Creates/uses a project `.venv` and installs `debugpy`
- Runs your local solution quickly with `<F5>`
- Syncs only the `Solution.<method>` implementation back to LeetCode (`:LeetSync`)

## Install (plug and play)

```lua
{
  "TheRealSlimTony/local_leetcode",
  dependencies = { "kawre/leetcode.nvim" },
  opts = {},
}
```

No extra hooks are required in `leetcode.nvim`.

## Optional configuration

By default, workspaces are created in your current working directory (`cwd`).

If you prefer a fixed folder, set:

```lua
vim.g.leetlocal_root = "~/code/leetcode"
```

Or pass it directly in plugin opts:

```lua
{
  "TheRealSlimTony/local_leetcode",
  dependencies = { "kawre/leetcode.nvim" },
  opts = {
    root = "~/code/leetcode",
  },
}
```

## Generated files

Each problem workspace contains:

- `statement.md` - plain-text/markdown statement
- `examples.txt` - extracted input/output examples
- `solution.py` - your local solution + auto-generated assert runner in `__main__`
- `run_examples.py` - small helper runner

## Commands

- `:LeetLocal` / `:leet_local`
  - Create or refresh local workspace for current question
  - Open local `solution.py` in the LeetCode layout
  - Enable `<F5>` on that question buffer

- `:LeetLocalCode` / `:leet_local_code`
  - Alias for `:LeetLocal`

- `:LeetSync` / `:leet_sync`
  - Sync local `Solution.<method>` from `solution.py` back into LeetCode buffer

- `:LeetLocalSync` / `:leet_local_sync`
  - Alias for `:LeetSync`

- `:LeetLocalOpen` / `:leet_local_open`
  - Open `statement.md` in a split

- `:LeetLocalVenv` / `:leet_local_venv`
  - Create/update `.venv` and ensure `debugpy` is installed

## Daily workflow

1. Open a problem in `leetcode.nvim`
2. Run `:LeetLocal`
3. Edit `solution.py`
4. Press `<F5>` to run local examples quickly
5. Run `:LeetSync` to copy only the method implementation back to LeetCode
6. Submit as usual from `leetcode.nvim`

## Notes

- Currently supports `python3` LeetCode questions.
- Method sync is class/method aware: it updates `class Solution` + target method only.
- If auto-assert generation cannot parse an example cleanly, it leaves a clear comment in `solution.py` so you can add manual assertions.
