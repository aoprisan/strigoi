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
deps: [Dep { name: "strigoi", source: .Git { url: "https://github.com/aoprisan/strigoi", tag: "v0.8.1", path: "lib" }, caps: [.Fs, .Clock, .Random] }]
grants: [Grant { source: .Blood, via: ["strigoi", "kv"], caps: [.Fs] }]
```

Your package's own `caps` must include those three. `.Random` is only used for [encrypted journals](#encrypted-journals). strigoi needs Blood 0.0.30, which [can't open every older journal](#upgrading).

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
- **A letter without a time goes before every letter with one**, even an overdue one. So a timer, or the silence of [`ask_until`](#séances), comes only once no other letter is waiting. An actor whose mailbox never runs empty, for example because it always writes to itself with `n.tell`, never gets it.
- **A letter is never skipped.** If the handler fails or a step is in doubt, the letter stays and blocks its actor. Fix the cause, use `c.visit(actor)` to `settle` or `clear` its steps, or `c.stake(actor)` to set the letter aside. A staked letter can be put back with `unstake` or destroyed with `burn`.

`c.vigil` runs the whole crypt: it gives everyone with a letter due a turn, sleeps until the next one is due, and returns when no letters are left. An actor that keeps writing to itself with `n.tell_at` keeps the vigil going for good. If one letter fails, the vigil ends with that error; to let the others go on, catch it, `stake` the letter and return true.

By default every letter waits for the disk. If one request makes many letters, let them wait together:

```blood
priv fn request(mut c: strigoi.Crypt, id: str, m: Order) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let sheaf = c.gather()
    defer c.bind(move sheaf)?
    let _ = c.send("orders", id, m)?
    while (c.wake("orders", Book {}) { n, book, m: Order => take(mut n, book, m) }?) {}
}
```

- **All of it is on disk when `bind` returns, so answer only then.** Before that, a crash may take back what `look` already shows. It takes the last letters and never one from the middle, and each letter still counts as a whole and once.
- **You can't forget to bind:** a sheaf is linear, so the compiler refuses a path without it.
- **Steps stay safe.** Before the work of a step in `n.life` runs, everything so far is put on disk. So letters with steps gain little.

One process owns a crypt and wakes one actor at a time. `c.look(actor)` reads a state and `c.tombs()` lists every actor.

### Séances

An actor can ask another one something. The answer comes back as a letter, so neither waits, and both may crash in between:

```blood
priv fn seance(mut c: strigoi.Crypt, until: std.time.Timestamp) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let _ = c.send("medium", "start", 7u64)?
    c.vigil() { c, name =>
        if name == "ghost" {
            c.wake(name, 0u64) { n, heard, q: u64 =>
                if n.asker() is .Some(who) { n.reply(who, q * 2) }
                heard + 1
            }?
        } else {
            c.listen(name, 0u64) { n, sum, mail: strigoi.Mail<u64, u64> => match mail {
                .Letter(q) => { n.ask_until("ghost", "q$q", until, q)?; sum }
                .Answer(_, a) => sum + a
                .Silence(_) => sum
            } }?
        }
    }?
}
```

- **An actor that asks uses `listen`** in place of `wake`. It gets each letter as `Mail.Letter`, `Mail.Answer` or `Mail.Silence`. All its answers must have one type.
- **With `ask_until`, exactly one of answer and silence is handled.** An answer that comes too late, or twice, is dropped. Silence doesn't show that the other actor did nothing. `ask` waits for ever.
- To answer in a later letter, keep `n.asker()` in the state.

## Haunting

`haunt` is a step that won't let go. It tries until the work succeeds or the tries run out, and waits longer after each failure:

```blood
let page = strigoi.haunt(mut l, "fetch", strigoi.Haunting { tries: 5 }) { => try fetch() }?
```

Tries are counted on disk before they run, so a process that crashes on every try runs out too. When the last one fails you get its error, and later lives halt as `Spent` without trying. Like `.Retry`, use it only for work that is safe to repeat.

A job that is started every night shouldn't stay stuck because of one long outage. `every_life: true` counts anew each time the run is started. The last error then isn't final, so don't go on with another step after it: let the run end, and start it again later. Nothing stops a process that crashes on every try, except whoever restarts it.

## Omens

An omen is a step that only someone outside can finish, such as an operator who has to approve something:

```blood
if !strigoi.omen<bool>(mut l, "approval", "Send 50 kW to the battery?")? { return call_off(mut l)? }
```

Until there is an answer, it halts as `Awaiting`. Let that end the process. Then someone runs `tend answer journal approval true --run ID`, or your own program calls `l.answer("approval", true)`, and the next life goes on from there. `l.question(name)` is the text to show them. An answer can't be changed, because the run may have acted on it. To answer while the process runs, leave an [offering](#offerings).

`omen_until` also takes a deadline and a default. Once the deadline has passed, the default becomes the answer. Nothing wakes the run by itself, so start it again after the deadline. A late answer counts until then.

## Offerings

Only one process can open a journal, but anyone can leave something at the grave. It takes a file next to the journal, which the process that has it open picks up:

```blood
/// In the program that does the work: waits up to ten minutes for an answer, then halts as before.
priv fn ask_and_wait(mut l: strigoi.Life) -> bool needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    l.linger(std.time.seconds(600))
    strigoi.omen<bool>(mut l, "approval", "Send 50 kW to the battery?")?
}

/// In another program, at any time.
priv fn say_yes(dir: str, run: str) needs { std.sys.Fs, std.sys.Clock, std.sys.Stdio } fails { strigoi.Halt } {
    if !strigoi.offer_answer(dir, run, "approval", true)? { std.sys.Stdio.eprintln("there is an answer already") }
    strigoi.offer_letter(dir, "bell", "ring 7", "ding")?
}
```

From a shell, `tend offer journal approval true --run ID` leaves an answer and `tend post journal bell '"ding"' --id 'ring 7'` a letter. `tend offerings journal` shows what wasn't taken yet.

- **Leaving isn't answering.** When the call returns, the offering is on disk, but only the run can say whether it uses it. A second answer is refused while the first one lies there, and thrown away once the question has its answer.
- **An answer counts only once the question was asked.** One that was left before is thrown away, since nobody could know what they agreed to.
- **An answer of the wrong type** is set aside as `.refused`, and the question stays open.
- **Letters are delivered once per id**, as with `send`, however often either side dies. `vigil` does it by itself; if you call `wake` yourself, call `c.collect()` first. With `c.linger(time)`, a vigil waits for more letters instead of ending when there are none.
- A run looks once a second while it lingers, and otherwise once when it gets to the omen. A vigil that sleeps for a later letter also looks once a second, or once a minute if nobody ever left anything.
- **Whoever may write to the directory may answer.** Offerings aren't encrypted, even if the journal is. The files can only be read by the user who left them, so both programs must run as the same user.
- An omen inside a letter can't be answered this way.

## Last will

Settings can change between two lives, and then a run would go on with something else than it began with. `will` records what the run was asked to do:

```blood
priv fn deliver(dir: str, run: str, kw: u64) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let l = strigoi.rise(dir, run)?
    defer strigoi.Life.rest(move l)?
    let kw = l.will(kw)?
    let _ = strigoi.step(mut l, "send", .Once) { => "send $kw kW" }?
    l.amen()?
}
```

The first life's will counts, and later lives get that one back whatever they were given. It is on disk when `will` returns, so [`restless`](#restless-runs) lists the run even if it dies before its first step. `l.last_will<u64>()` reads it, for a program that goes on with runs it didn't start.

It isn't a step, so you can add one to runs that are under way. If its type changes, old runs halt as `Corrupt("will")`. A [child](#children) has a will of its own.

## Children

`child` runs a function as part of the run, under a name of its own. Its steps are recorded as `NAME/STEP`, so one function can serve several times:

```blood
priv fn parcel(mut l: strigoi.Life, to: str) -> str needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let _ = strigoi.step(mut l, "pack", .Retry) { => true }?
    strigoi.step(mut l, "send", .Once) { => "sent to $to" }?
}

priv fn ship(mut l: strigoi.Life) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let _ = strigoi.child(mut l, "first") { l => parcel(mut l, "Cluj")? }?
    let _ = strigoi.child(mut l, "second") { l => parcel(mut l, "Iași")? }?
}
```

Once a child has its result, it isn't entered again. Children run one after the other, in the same journal and process. From outside, use the full name: `settle` takes `second/send`, and so does `undo`.

## Molting

Old runs must find their old steps, or they halt as `Diverged`. To change the steps while such runs are unfinished, ask `molt`:

```blood
priv fn weigh_and_send(mut l: strigoi.Life) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    if l.molt("weigh before sending")? { let _ = strigoi.step(mut l, "weigh", .Retry) { => 12u64 }? }
    let _ = strigoi.step(mut l, "send", .Once) { => true }?
}
```

It returns false for a run that already went past this place, and true for any other, in every later life too. To drop a step, run it only if `molt` returns false. Give each change its own name, and remove the check when no older run is left. `molt` covers adding and dropping steps, not a step whose result changes type: give that one a new name.

## Autumn

`l.amen()` says that a run is finished. Say it last: after it, a new step halts as `Finished`. Then `c.autumn(older)`, or `tend autumn journal 30`, buries every run that said amen or was all undone more than that long ago.

A run that didn't say so is left alone, even if all its steps are done, since it may have been interrupted before the next one. That includes runs from before 0.4. A buried run's id starts over, so keep runs for longer than anything might start them again.

## Restless runs

A program that starts now and then, such as a nightly job, should first go on with what it didn't finish. A crypt knows which runs those are:

```blood
priv fn night(dir: str, today: str) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let runs: Vec<str> = {
        let c = strigoi.Crypt.open(dir)?
        defer strigoi.Crypt.seal(move c)?
        let open = c.restless()?
        if c.fate(today)? is .None { open.push(today.clone()) }
        open
    }
    for run in runs { work(dir, run)? }
}

priv fn work(dir: str, run: str) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    let l = strigoi.rise(dir, run)?
    defer strigoi.Life.rest(move l)?
    let _ = strigoi.step(mut l, "copy", .Retry) { => true }?
    l.amen()?
}
```

`restless` lists the runs that neither said amen nor are all undone. `fate` tells how one run stands, and is `.None` for an id that was never used. Seal the crypt before you `rise`, since both lock the journal.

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

## Encrypted journals

`rise_sealed` and `Crypt.open_sealed` encrypt everything the journal stores as a value: results, questions, states, letters and times. Make the key with `openssl rand -hex 32`:

```blood
priv fn open_with_key(hex: str) -> strigoi.Life needs { std.sys.Fs, std.sys.Random } fails { strigoi.Halt } {
    let key = strigoi.Key.from_hex(hex) ?? { fail strigoi.Halt.Sealed }
    strigoi.rise_sealed("journal", "order-1042", key)?
}
```

> **Don't rely on this for secrets that matter.** It uses ChaCha20-Poly1305 and HKDF-SHA256 from Blood's standard library, which nobody has audited, and nobody has audited strigoi either.

- **Still readable:** run ids, step names, actor names, the ids of letters and questions, sizes, and how much there is.
- **Not noticed:** someone who puts back an older copy of the whole journal.
- **A lost key is a lost journal.** Keep it somewhere else than next to the journal.
- A journal is encrypted from its first use or not at all. Anything else halts as `Sealed`. There is no way yet to change the key.
- The sexton reads the key from `STRIGOI_KEY`.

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

`answer` answers an [omen](#omens). `offer`, `post` and `offerings` are the exception to stopping the program first: they [leave something](#offerings) for it while it runs. `--actor NAME` in place of `--run` works on the letter that actor is stuck on. `clear`, `bury`, `autumn`, `tombs`, `stake`, `unstake`, `burn` and `forget-ids` do what the library calls of the same name do. The sexton can't check that a result has the type the step returns. If it hasn't, the next life halts with `Corrupt`, and you can settle it again.

## What it guarantees

These hold as long as the disk keeps what it reported as synced:

- **The start is on disk before a step's work runs**, and its result is on disk before `step` returns.
- **A step that returned doesn't run again** in later lives. They get the recorded result.
- **A `.Once` step runs at most once**, unless you `clear` it. If it started but no result was recorded, the next life halts with `Halt.InDoubt`. It may or may not have taken effect, and strigoi won't guess.
- **A `.Retry` step runs again** until a result is recorded, so its work can happen several times. Use it only for work that is safe to repeat.
- **A torn write doesn't end the run.** When the power fails during a write, the disk may keep part of it. The next life cuts off that part, which nobody was told about. Damage to anything acknowledged is refused as `Store(.Corrupt)` instead. One case escapes that: damage to the last few small writes, on a disk that also lost power before the system stored their length, looks like a torn write.
- **A failure proves nothing.** If a step's work fails, the step stays started: a timeout doesn't show that nothing happened. The next life treats it like a crash.
- **`sleep_until` waits for the first deadline it recorded.** A restart waits only for the time left.

The tests cut the power before and after every disk write, in 16 variants each, and check these promises after a restart. One goes through 200 variants per write, enough to tear the log and lose the record of its length in the same crash. `just harrow` also lets a real disk run full in the middle of a letter, over and over, and counts the letters afterwards. A limit on the size of files stands in for the full disk.

## When a run halts

| `Halt` | Meaning | What to do |
|---|---|---|
| `InDoubt(step)` | A `.Once` step started and nobody knows how it ended | Find out, then `settle` or `clear` it |
| `Reused(step)` | One life used the same step name twice, even if the first try failed | Give each step its own name, such as `"send 3"` in a loop |
| `Diverged(step)` | The steps came back in a different order | Restore the old order, or use a new run id |
| `Corrupt(step)` | A recorded value can't be read, usually because the step's type changed | Restore the type, or `clear` the step |
| `Unknown(step)` | Nothing here has that name | Check the name with `steps` |
| `Finished(step)` | `settle` or `answer` named a step that has its result, or a run that said amen reached a new step | Leave the result, or move `amen` to the end |
| `Sealed` | Wrong key, or a key where there is none or the other way round | Open it the way it was started |
| `Awaiting(step)` | An omen has no answer yet | `answer` it, then start again |
| `Abandoned(step)` | The run was given up with `unwind`, so it starts no new steps | Nothing, if it is all undone. Otherwise make sure the code gets back to `unwind` |
| `Spent(step)` | `haunt` has used up its tries | Fix the cause, then `clear` or `settle` the step, or allow more tries |
| `Store(error)` | The journal failed; `.Locked` means another process has it open. After a failed write, such as on a full disk, every further one halts as `Store(.Poisoned)`, and trying again in the same process doesn't help | Fix the cause, such as making room, then open the journal anew or start again |

Tools for the person sorting it out:

- `l.steps()` lists each step with its place and state: `Started`, `Awaiting`, `Done` or `Settled`. `l.chronicle()` adds times, tries and questions.
- `l.settle(step, value)` records the result you verified. The value must have the type the step returns. You can settle again to correct it.
- `l.clear(step)` forgets a step, so the next life runs it again.
- `l.key(step)` is an idempotency key to send with a request, so the other side can drop repeats. It depends only on the run id and step name, so keep run ids unique.

## Traps

**Catch a step's own errors with a `try` block.** `try { strigoi.step(..)? } catch { .. }` works. The compiler refuses the short form, `try strigoi.step(..)`, when the step's work has an error type of its own.

**Branch only on recorded results.** Each life must reach the same steps in the same order. If you catch an error and run a fallback step, the next life may not hit that error, takes the other path and halts as `Diverged`. Return the outcome from the step as a value, then branch on it. Adding steps at the end is fine; renaming, inserting or removing recorded ones isn't, unless you ask [`molt`](#molting).

**Sync the files a step makes.** The journal only remembers that the step is done. If its file wasn't on disk yet when the power failed, the next life looks for something that isn't there. `std.sys.Fs.write` syncs the file and its name. After `rename` or `make_dir_all`, sync the directory above with `sync_dir_os`. [`ossuary/files.blood`](ossuary/files.blood) does both.

**Record what a run was asked to do.** Settings can change between two lives. Pass them through [`will`](#last-will), and use only what it returns.

**Close the life on every path.** `Life` is linear, so the compiler insists. `defer strigoi.Life.rest(move l)?` right after `rise` covers it.

### Waiting under a watchdog

**`sleep_until`, `haunt`, `vigil` and an omen that lingers sleep without a sign of life.** If something kills your process when it is silent for too long, as [draculea](https://github.com/aoprisan/draculea), a systemd watchdog or a liveness probe does, it kills a healthy one in the middle of the wait. The next life waits on and is killed too, until the deadline passes or the watchdog gives up. In `haunt` every life uses up at least one more try. With `every_life` the tries never run out, so only the watchdog ends it.

**Give it a heartbeat.** Inside `strigoi.Beating(every)`, all these waits beat when they start, every so often, and when they are over:

```blood
priv fn wait_with_pulse(dir: str, until: std.time.Timestamp) needs { std.sys.Fs, std.sys.Clock } fails { strigoi.Halt } {
    provide { strigoi.Heart.File("/run/app/alive") } {
        provide { strigoi.Beating(std.time.seconds(2)) } {
            let l = strigoi.rise(dir, "order-1042")?
            defer strigoi.Life.rest(move l)?
            strigoi.sleep_until(mut l, "cool down", until)?
        }
    }
}
```

- **`Heart.File(path)`** sets a file's time, for a probe that checks how old it is.
- **For anything else, write the layer yourself.** For draculea it is one line: `layer Heart.Draculea: strigoi.Heart needs { std.sys.Stdio } { fn beat() { draculea.beat() } }`.
- **Beat at least three times as often** as the watchdog wants to hear from you.
- The beats come from the loop that waits, not from a thread of its own, so a process that hangs goes quiet.
- **Wait for days outside the process.** An [omen](#omens) with a deadline halts at once. Rest the life, and rise again when there is an answer or the deadline has passed.

A step's own work is yours: if it takes long, give the signs from in there.

## Limits

- **No secrets.** Step results are stored as plain JSON, unless the journal is [encrypted](#encrypted-journals), and that is unaudited.
- One process per journal directory, and one step or letter at a time. No distributed workers and no web UI.
- Results must survive a trip through JSON. A NaN or infinite float doesn't: the step finishes, but the next life halts with `Corrupt`.
- A journal grows until you bury finished runs, one by one with `bury` or all the old ones with [`autumn`](#autumn). A buried run's id starts over: its steps run again. The ids of letters stay until you forget them with `forget_ids` or the sexton. What an actor's state was before its last letter takes no room for long: a journal of some MB can be several times as large as what is alive in it, until `kv` merges its tables in the middle of a write. With 200 MB alive, the longest such write took 0.6 seconds.
- Every write waits for the disk once, and twice if it crosses into another 512-byte sector. A step takes two writes, a sent letter one, and handling a letter one more on top of its steps.
- `Life.key` inside a letter depends on the actor's name and the letter's number, so two crypts with the same actor names share keys.
- Waits give no sign of life unless you provide `Beating`. See [Waiting under a watchdog](#waiting-under-a-watchdog).
- `sleep_until` follows the wall clock. Setting the clock forward ends the wait early.
- The chronicle's times come from the wall clock too, so they are only as right as that is.
- Keys from `l.key` use Blood's unaudited SHA-256. They are for spotting repeats, not for security.
- The journal format can change in any version before 1.0.
- Offerings from a power cut or a kill in the middle of leaving one can stay behind as files that nothing reads. They do no harm.
- Steps recorded before 0.4 have no times.

### Upgrading

0.7 and 0.8 need Blood 0.0.26, 0.0.27, 0.0.28 or 0.0.30, and none of them can read the table files (`sst-*.sst`) of earlier ones. A journal gets its first table file after about 8 MB. From 0.0.26 to 0.0.27, from there to 0.0.28 and from there to 0.0.30 nothing changes: each opens the journals of the other, also with table files.

- **Until 0.7.3** an actor was slower the more letters had been through its mailbox since `kv` last merged its tables. Nothing has to be converted.
- **Until 0.7.2** every state or result of 1 KB and more went into a blob file (`blob-*.b2b`), and those never went away. 0.7.3 makes none, and gives back the old ones bit by bit: after every 8 MB written it looks which blob files are at least half dead, once `kv` has merged the tables that pointed to them. What is alive and never written again stays in its blob file. 0.7.2 opens its journals as well.
- **Without a table file**, 0.7 opens journals written by any earlier version.
- **With one**, it halts with `Store(.Corrupt)` and leaves the journal as it was. Finish its runs with the version that wrote it, then start with an empty directory.
- **An empty journal knows of no earlier run.** Don't raise a finished run in it again under the same name, or its steps happen a second time.

Don't go back to an older version with a journal that a later one has opened. 0.5 and older ignore a will and go on with whatever settings they were started with. Before 0.4, strigoi doesn't know that a run was given up and would carry on with it. 0.1 doesn't record how much was acknowledged, so the later version could cut off results after a torn write.

## Development

```sh
blood pkg fetch        # once, after cloning
just check test lint
just demo
just hunt
just bury-alive
just harrow
```

`just demo` runs a simulated flex activation (reserve, get approval, send setpoint, wait for ack, confirm, settle), kills it twice with SIGKILL and shows what each restart skips and what is in doubt. Then it does it again with an operator who refuses (no answer in 15 minutes would count as no), and kills it while it cancels the reservation. The code is in [`demo/flex.blood`](demo/flex.blood).

`just hunt` kills a coven of five actors up to 20 times with SIGKILL while they pass coins around, then checks that every coin is still there. The code is in [`coven/coven.blood`](coven/coven.blood).

`just harrow` kills a run of 40 steps with SIGKILL at random moments, about 600 times by default. The steps leave marks in a file, and a script counts them: no `.Once` step may have run twice, and no step may have returned two different results. `just harrow 10000` goes on for longer. Then it leaves 5000 letters for a running vigil while both sides are killed, and checks that each arrived once.

`just bury-alive` does the same to the backup job below, and checks after every kill that each stored backup matches its checksum and that nothing was deleted without a yes.

## The ossuary

A small but complete job built on strigoi: a nightly backup. It packs a directory into a tar file, uploads it in parts, reads it back to check it, and only then shows it under its name. If there are more backups than you want to keep, it asks before it deletes the oldest.

```console
$ blood build ossuary.main -o ossuary-bin
$ ./ossuary-bin keep ~/notes /mnt/backups ~/.ossuary --copies 7
2026-12-29: starting
  pack /home/ana/notes
  upload part 1 of 1
  check
2026-12-29: the backup is safe. Delete 2026-12-22?
  ossuary answer /home/ana/.ossuary 2026-12-29 yes|no
$ ./ossuary-bin restore /mnt/backups 2026-12-29 ~/restored
2026-12-29: 212 files restored to /home/ana/restored
```

Start it from cron as often as you like: it goes on with whatever was interrupted, and makes one backup a day (in UTC). A question that nobody answers within 20 hours counts as no, and the next night asks again. You can answer while a backup is at work: the answer waits for it.

- **It is an example, not a backup tool to rely on.** The storage service is simulated by a folder, and backups aren't encrypted.
- It keeps contents, names, modes, times and symbolic links. It doesn't keep owners, extended attributes or hard links, which become separate files. It leaves out sockets, pipes and devices with a warning, and refuses names that aren't UTF-8.
- A file that changes while it is read may be a mix of old and new. You get a warning.

The job is in [`ossuary/backup.blood`](ossuary/backup.blood).
