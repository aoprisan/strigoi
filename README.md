# strigoi

Durable execution for [Blood](https://blood-lang.org), as a library. Write a job as named steps. If the process crashes, start it again: finished steps return their recorded results instead of running, and the job carries on from there. There is no server, only a journal directory.

> **Not for live plants.** Blood is pre-alpha, and so is this. Don't let it control real equipment, move money or do anything else you can't afford to get wrong. It is tested on a simulated disk and by killing a real process, not on hardware that lost power.

## Example

```blood
namespace app

priv fn order(dir: str) -> str needs { std.sys.Fs, std.sys.Stdio } fails { strigoi.Halt } {
    let l = strigoi.rise(dir, "order-1042")?
    defer strigoi.Life.rest(move l)?
    let id = strigoi.step(mut l, "charge", .Once) { => std.sys.Stdio.eprintln("charging"); "ch_81" }?
    strigoi.step(mut l, "send receipt", .Retry) { => "receipt for $id" }?
}

pub fn main() -> u8 {
    provide { std.sys.Host } {
        try { std.sys.Stdio.eprintln(order("journal")?); 0 } catch {
            strigoi.Halt.InDoubt(name) => { std.sys.Stdio.eprintln("check '$name' by hand"); 2 }
            e => { std.sys.Stdio.eprintln("halted: $e"); 1 }
        }
    }
}
```

Run it twice: the second run prints the receipt without charging again.

Add this to `package.blood`, then run `blood pkg lock`:

```blood
deps: [Dep { name: "strigoi", source: .Git { url: "https://github.com/aoprisan/strigoi", tag: "v0.1.0", path: "lib" }, caps: [.Fs, .Clock] }]
grants: [Grant { via: ["strigoi", "kv"], caps: [.Fs] }]
```

strigoi needs Blood 0.0.25.

## What it guarantees

These hold as long as the disk keeps what it reported as synced:

- **The start is on disk before a step's work runs**, and its result is on disk before `step` returns.
- **A step that returned doesn't run again** in later lives. They get the recorded result.
- **A `.Once` step runs at most once**, unless you `clear` it. If it started but no result was recorded, the next life halts with `Halt.InDoubt`. It may or may not have taken effect, and strigoi won't guess.
- **A `.Retry` step runs again** until a result is recorded, so its work can happen several times. Use it only for work that is safe to repeat.
- **A torn write doesn't end the run.** When the power fails during a write, the disk may keep part of it. The next life cuts off that part, which nobody was told about. Damage to anything acknowledged is refused as `Store(.Corrupt)` instead.
- **A failure proves nothing.** If a step's work fails, the step stays started: a timeout doesn't show that nothing happened. The next life treats it like a crash.
- **`sleep_until` waits for the first deadline it recorded.** A restart waits only for the time left.

The tests cut the power before and after every disk write, in 16 variants each, and check these promises after a restart.

## When a run halts

| `Halt` | Meaning | What to do |
|---|---|---|
| `InDoubt(step)` | A `.Once` step started and nobody knows how it ended | Find out, then `settle` or `clear` it |
| `Reused(step)` | One life used the same step name twice, even if the first try failed | Give each step its own name, such as `"send 3"` in a loop |
| `Diverged(step)` | The steps came back in a different order | Restore the old order, or use a new run id |
| `Corrupt(step)` | A recorded value can't be read, usually because the step's type changed | Restore the type, or `clear` the step |
| `Unknown(step)`, `Finished(step)` | `settle` or `clear` named a step that isn't there, or `settle` named one with its own result | Check the name with `steps` |
| `Store(error)` | The journal failed; `.Locked` means another process has it open | Fix the cause and start again |

Tools for the person sorting it out:

- `l.steps()` lists each step with its place and state: `Started`, `Done` or `Settled`.
- `l.settle(step, value)` records the result you verified. The value must have the type the step returns. You can settle again to correct it.
- `l.clear(step)` forgets a step, so the next life runs it again.
- `l.key(step)` is an idempotency key to send with a request, so the other side can drop repeats. It depends only on the run id and step name, so keep run ids unique.

## Traps

**Catch a step's own errors with a `try` block.** `try { strigoi.step(..)? } catch { .. }` works. The compiler refuses the short form, `try strigoi.step(..)`, when the step's work has an error type of its own.

**Branch only on recorded results.** Each life must reach the same steps in the same order. If you catch an error and run a fallback step, the next life may not hit that error, takes the other path and halts as `Diverged`. Return the outcome from the step as a value, then branch on it. Adding steps at the end is fine; renaming, inserting or removing recorded ones isn't.

**Close the life on every path.** `Life` is linear, so the compiler insists. `defer strigoi.Life.rest(move l)?` right after `rise` covers it.

## Limits

- **No secrets.** Step results are stored as plain JSON in the journal, unencrypted.
- One process per journal directory, and one step at a time. No distributed workers and no web UI.
- Results must survive a trip through JSON. A NaN or infinite float doesn't: the step finishes, but the next life halts with `Corrupt`.
- Nothing is deleted. A journal grows with every run it holds.
- `sleep_until` follows the wall clock. Setting the clock forward ends the wait early.
- Keys from `l.key` use Blood's unaudited SHA-256. They are for spotting repeats, not for security.
- The journal format can change in any version before 1.0.

## Development

```sh
just check test lint
just demo
```

`just demo` runs a simulated flex activation (reserve, send setpoint, wait for ack, confirm, settle), kills it twice with SIGKILL and shows what each restart skips and what is in doubt. The code is in [`demo/flex.blood`](demo/flex.blood).
