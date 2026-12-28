# strigoi

[![ci](https://github.com/aoprisan/strigoi/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/aoprisan/strigoi/actions/workflows/ci.yml)

Durable execution for [Blood](https://blood-lang.org), as a library. Write a job as named steps. If the process crashes, start it again: finished steps return their recorded results instead of running, and the job carries on from there. There is no server, only a journal directory.

In Romanian folklore, a *strigoi* is someone who won't stay dead. It has [runs](#example) that rise again, [actors](#undead-actors) that were never alive to begin with, and a [sexton](#the-sexton) to tend the graves.

> **Not for live plants.** Blood is pre-alpha, and so is this. Don't let it control real equipment, move money or do anything else you can't afford to get wrong. It is tested on a simulated disk and by killing a real process, not on hardware that lost power.

## Example

```blood
namespace app

priv fn order(dir: str) -> str needs { std.sys.Fs, std.sys.Clock, std.sys.Stdio } fails { strigoi.Halt } {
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
deps: [Dep { name: "strigoi", source: .Git { url: "https://github.com/aoprisan/strigoi", tag: "v0.4.0", path: "lib" }, caps: [.Fs, .Clock] }]
grants: [Grant { via: ["strigoi", "kv"], caps: [.Fs] }]
```

strigoi needs Blood 0.0.25.

## Undead actors

An actor is a name with a state and a mailbox, kept in a journal called a crypt. It has no thread. It lies still until you `wake` it, which hands it one letter and stores the state it returns.

```blood
namespace app

/// Counts knocks, and has the bell ring for each one.
priv fn haunt_house(mut c: strigoi.Crypt) needs { std.sys.Fs, std.sys.Clock, std.sys.Stdio } fails { strigoi.Halt } {
    let _ = c.send("door", "knock 1", 1u64)?
    c.vigil() { c, name =>
        if name == "door" {
            c.wake(name, 0u64) { n, knocks, m: u64 => n.tell("bell", "ding"); knocks + m }?
        } else {
            c.wake(name, 0u64) { n, rung, sound: str =>
                let _ = strigoi.step(mut n.life, "ring", .Once) { => std.sys.Stdio.eprintln(sound); true }?
                rung + 1
            }?
        }
    }?
}
```

- **Each letter changes the state once.** The new state, the letters sent with `n.tell` and the end of this letter reach the disk in one write. After a crash, either all of it happened or none.
- **The handler itself may run again** after a crash. Do outside work as steps of `n.life`, with the same promises as in a run.
- **Sending twice is safe.** `c.send(actor, id, message)` ignores an id that this actor has already had, so a sender that isn't sure can repeat itself. Ids are kept until you call `c.forget_ids(older)`, which leaves those of waiting letters alone. `n.tell` needs no id.
- **Letters come in order**, earliest due first, then as sent. `c.send_at` and `n.tell_at` hold one back until a given time. `c.stirs_at(actor)` says when to wake it next.
- **A letter is never skipped.** If the handler fails or a step is in doubt, the letter stays and blocks its actor. Fix the cause, use `c.visit(actor)` to `settle` or `clear` its steps, or `c.stake(actor)` to set the letter aside. A staked letter can be put back with `unstake` or destroyed with `burn`.

`c.vigil` runs the whole crypt: it gives everyone with a letter due a turn, sleeps until the next one is due, and returns when no letters are left. An actor that keeps writing to itself with `n.tell_at` keeps the vigil going for good. If one letter fails, the vigil ends with that error; to let the others go on, catch it, `stake` the letter and return true.

One process owns a crypt and wakes one actor at a time. `c.look(actor)` reads a state and `c.tombs()` lists every actor.

## Haunting

`haunt` is a step that won't let go. It tries until the work succeeds or the tries run out, and waits longer after each failure:

```blood
let page = strigoi.haunt(mut l, "fetch", strigoi.Haunting { tries: 5 }) { => try fetch() }?
```

Tries are counted on disk before they run, so a process that crashes on every try runs out too. When the last one fails you get its error, and later lives halt as `Spent` without trying. Like `.Retry`, use it only for work that is safe to repeat.

## Omens

An omen is a step that only someone outside can finish, such as an operator who has to approve something:

```blood
if !strigoi.omen<bool>(mut l, "approval", "Send 50 kW to the battery?")? { return call_off(mut l)? }
```

Until there is an answer, it halts as `Awaiting`. Let that end the process: nobody can answer while it holds the journal. Then someone runs `tend answer journal approval true --run ID`, or your own program calls `l.answer("approval", true)`, and the next life goes on from there. An answer can't be changed, because the run may have acted on it.

## Undoing a run

To give a run up, `unwind` it. It goes through the finished steps, the last one first, and asks you to `undo` each with its recorded result:

```blood
priv fn call_off(mut l: strigoi.Life) needs { std.sys.Fs, std.sys.Clock, std.sys.Stdio } fails { strigoi.Halt } {
    strigoi.unwind(mut l) { l, name =>
        if name == "reserve" {
            strigoi.undo(mut l, name, .Retry) { kw: u64 => std.sys.Stdio.eprintln("cancel $kw kW") }?
            return true
        }
        name == "measure" // needs no undoing
    }?
}
```

- **The decision is on disk before anything is undone.** After a crash, start the run again and it goes on undoing. It starts no new step, whatever the code does: that halts as `Abandoned`.
- **Get back to `unwind` in every life.** That happens by itself if a recorded result led there, such as an omen's answer. Otherwise check `l.fate()` right after `rise`.
- **An undo is a step too**, called `undo NAME`, with the same policies and the same doubts. strigoi can't promise that the outside world is back as it was, only that each undo ran and reported success.
- **A step in doubt stops the unwinding**, since nobody knows if there is anything to undo. `settle` it if it took effect, `clear` it if it didn't.
- Return false for a step you don't know. It halts as `Unknown` rather than being forgotten.

## The sexton

A command for whoever has to sort things out. Stop the program first, since only one process can open a journal.

```console
$ blood build sexton.main -o tend
$ ./tend runs journal
order-1042: 1 step, 1 unfinished
$ ./tend steps journal --run order-1042
1. charge: started, no result
$ ./tend settle journal charge '"ch_81"' --run order-1042
charge: settled as "ch_81"
```

`chronicle` shows the same steps with their times:

```console
$ ./tend chronicle journal --run activation-7
2026-12-28T17:02:11Z  1. reserve: done, took 41 ms
2026-12-28T17:02:11Z  2. approval: waiting for an answer: Send 50 kW to the battery?, 12 min ago
```

`answer` answers an [omen](#omens). `--actor NAME` in place of `--run` works on the letter that actor is stuck on. `clear`, `bury`, `tombs`, `stake`, `unstake`, `burn` and `forget-ids` do what the library calls of the same name do. The sexton can't check that a result has the type the step returns. If it hasn't, the next life halts with `Corrupt`, and you can settle it again.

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
| `Awaiting(step)` | An omen has no answer yet | `answer` it, then start again |
| `Abandoned(step)` | The run was given up with `unwind`, so it starts no new steps | Nothing, if it is all undone. Otherwise make sure the code gets back to `unwind` |
| `Spent(step)` | `haunt` has used up its tries | Fix the cause, then `clear` or `settle` the step, or allow more tries |
| `Store(error)` | The journal failed; `.Locked` means another process has it open | Fix the cause and start again |

Tools for the person sorting it out:

- `l.steps()` lists each step with its place and state: `Started`, `Awaiting`, `Done` or `Settled`. `l.chronicle()` adds times, tries and questions.
- `l.settle(step, value)` records the result you verified. The value must have the type the step returns. You can settle again to correct it.
- `l.clear(step)` forgets a step, so the next life runs it again.
- `l.key(step)` is an idempotency key to send with a request, so the other side can drop repeats. It depends only on the run id and step name, so keep run ids unique.

## Traps

**Catch a step's own errors with a `try` block.** `try { strigoi.step(..)? } catch { .. }` works. The compiler refuses the short form, `try strigoi.step(..)`, when the step's work has an error type of its own.

**Branch only on recorded results.** Each life must reach the same steps in the same order. If you catch an error and run a fallback step, the next life may not hit that error, takes the other path and halts as `Diverged`. Return the outcome from the step as a value, then branch on it. Adding steps at the end is fine; renaming, inserting or removing recorded ones isn't.

**Close the life on every path.** `Life` is linear, so the compiler insists. `defer strigoi.Life.rest(move l)?` right after `rise` covers it.

## Limits

- **No secrets.** Step results are stored as plain JSON in the journal, unencrypted.
- One process per journal directory, and one step or letter at a time. No distributed workers and no web UI.
- Results must survive a trip through JSON. A NaN or infinite float doesn't: the step finishes, but the next life halts with `Corrupt`.
- A journal grows until you `bury` finished runs with `Crypt.bury` or the sexton. A buried run's id starts over: its steps run again. The ids of letters stay until you forget them with `forget_ids` or the sexton.
- Every write waits for the disk twice. A step takes two writes, a sent letter one, and handling a letter one more on top of its steps.
- `Life.key` inside a letter depends on the actor's name and the letter's number, so two crypts with the same actor names share keys.
- `sleep_until` follows the wall clock. Setting the clock forward ends the wait early.
- The chronicle's times come from the wall clock too, so they are only as right as that is.
- Keys from `l.key` use Blood's unaudited SHA-256. They are for spotting repeats, not for security.
- The journal format can change in any version before 1.0.
- 0.4 opens journals written by any earlier version. Steps recorded before 0.4 have no times.
- Don't go back to an older version with a journal that a later one has opened. Before 0.4, strigoi doesn't know that a run was given up and would carry on with it. 0.1 doesn't record how much was acknowledged, so the later version could cut off results after a torn write.

## Development

```sh
blood pkg fetch        # once, after cloning
just check test lint
just demo
just hunt
```

`just demo` runs a simulated flex activation (reserve, get approval, send setpoint, wait for ack, confirm, settle), kills it twice with SIGKILL and shows what each restart skips and what is in doubt. Then it does it again with an operator who refuses, and kills it while it cancels the reservation. The code is in [`demo/flex.blood`](demo/flex.blood).

`just hunt` kills a coven of five actors up to 20 times with SIGKILL while they pass coins around, then checks that every coin is still there. The code is in [`coven/coven.blood`](coven/coven.blood).
