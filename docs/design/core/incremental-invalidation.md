# Incremental Invalidation (Phase ① design)

A proposal. The clean walk and the host's present step each recompute, every
frame, the set of nodes a change reaches, by walking parent chains from the
changed readers into a fresh `Set`. That is the "why does every frame cost
O(readers × depth)" answer, and it is the same disease in two bodies:

- Core — `Renderer.affectedNodes(reading:)` (Render/Renderer.swift:365)
- Host — `MountedTree.frameMounts(states:properties:)` (Tree/MountedTree.swift:303)

This document fixes both at the node that produces the cost, with one shared
mechanism — a per-epoch dirty mark — and two smaller ones (CycleBoard indexing,
StateImage lanes) so that the cycle does no full-board scan and no byte churn.

The mechanism replaces a *query-time* build of an affected set with a
*change-time* mark of the nodes, so that a walk reads dirtiness in O(1) and no
temporary `Set` is allocated. It adds no cache of values, only a generation
counter, so it holds to the "few caches" constraint.

## One epoch dirty mark

Each node owns a generation stamp. Each tree owns a monotonic counter.

```text
  tree   var epoch: Int        // bumped once per render / per present
  node   var dirtyEpoch: Int   // 0 = clean; == tree.epoch = dirty this frame

  mark(node):                       // called when a state or property changes
     var current = node
     while current.dirtyEpoch != tree.epoch {
         current.dirtyEpoch = tree.epoch
         current = current.parent   // stops at the first already-marked ancestor
     }

  isDirty(node) = node.dirtyEpoch == tree.epoch      // O(1), no set, no hash

  // render/present walk down the tree normally; at each node it asks isDirty.
  // when the frame is consumed, tree.epoch &+= 1 — every node becomes clean
  // again without a clearing pass.
```

The walk-up runs at *change* time, not every frame, and it terminates at the
first ancestor already marked in this epoch, so overlapping changes inside one
frame share their ancestors exactly as the old `.inserted` short-circuit did —
except the result persists for the frame instead of being thrown away, and the
downstream walk never hashes.

Correctness rests on two properties the old set had:

1. A node is revisited iff it or a descendant read a changed state. `mark`
   starts from each reader and climbs, so exactly the reader-ancestry closure
   carries `dirtyEpoch == epoch`. The downward walk descends only through
   dirty nodes, which is the same pruning `affectedNodes` gave the differ.
2. After consumption the whole tree must be clean. Bumping `epoch` does that in
   O(1). An old stamp is simply never equal to the new epoch. A node that leaves
   the tree is dropped with its object, so no stale epoch survives it.

### Core instantiation

`RenderedNode` (Diff/Tree.swift:49) gains `var dirtyEpoch: Int = 0`. The
renderer holds `epoch`. `Renderer.stateChanged` / the transaction that today
fills `changed` resolves each changed state to its reader nodes through
`readingNodes[state]` (already O(1) per state) and calls `mark` on each, instead
of leaving `affectedNodes` to rebuild the closure at render time.
`differ.revisit` (Diff/Differ.swift:163) then asks `isDirty(node)` per node
rather than `affected.contains(ObjectIdentifier(node))`, deleting the set build.
`renderHost`'s road test (Renderer.swift:436) keeps using `rootReads`/`untracked`
for the clean-vs-full-vs-build decision; only the set construction goes away.

The `reads` `didSet` (Tree.swift:112) still calls `reading`/`unreading`/`index`
— that bookkeeping maps a state to its readers and is unchanged. What changes is
that those readers, on their state's *next change*, mark upward once.

### Host instantiation

`MountedElement` (Tree/MountedElement.swift) gains the same `dirtyEpoch`, and
`MountedTree` the same `epoch`. `frameMounts` currently returns a `Set<UInt64>`
of affected mounts by climbing from `stateMounts[state]` and `properties.keys`.
Instead, when a binding or property lands on an element it calls the tree's
`mark(element)`, climbing `MountedElement.parent` (MountedTree.swift:309). The
present recursion (MountedTree `present` → `applyFrame`, MountedElement.swift:687)
asks `isDirty` per node. `presentFrame`'s `Set<Prop>` work can then collapse to
a mask because only genuinely dirty nodes are entered.

Both trees use the identical `mark`/`isDirty`/`epoch` shape; a small shared
`DirtyEpoch` value type (in Core, re-used by Host) expresses it once. The
ancestry it walks is per-tree — Core nodes and Host mounts are different objects
— but the algorithm is single-sourced.

## CycleBoard indexes instead of scanning

`Book` (Cycle/Cycle.swift:306) keeps `storages` as a flat `[WeakStorage]` and
`engines` as a flat array. Three places pay for that every frame:

- `cycle()` latches (Cycle.swift:225) and publishes (Cycle.swift:277) by looping
  *all* storages, whether or not they hold anything; idle windows contribute a
  full pass each — the "more windows, more lag" symptom.
- `place(of:)` (Cycle.swift:323) finds an engine by `firstIndex`, O(engines),
  called at least twice per running engine per frame.
- `dirty()` (Cycle.swift:135) loops all storages again and `.sorted` its result.

The fix keeps insertion order but stops treating "registered" as "has work".

```text
  storages   stays [WeakStorage] for order, plus
             var pending: Set<ObjectIdentifier>  // storages with a write since latch
  engines    stays [EngineEntry] for order, plus
             var place: [Int: Int]               // id -> index, kept sorted-maintained
```

- `write`/`told` (Cycle.swift:79/105) insert the storage's id into `pending` (and
  a `due` engine is already tracked by `stirring`). 
- `cycle()` latches and publishes over `pending` only, clearing it at the end.
  `report.written` collects into a small array that is `sorted` once — the set is
  the dirty subset, not the board, so it is tiny.
- `place(of:)` reads the dictionary; `arm`/`disarm`/`rearm` update `place` after
  the sort so indices stay valid.
- `hold` (Cycle.swift:60) drops its `removeAll { nil }` full sweep: a weak slot
  that is nil is simply skipped when it appears in `pending`, and `pending` is
  rebuilt each cycle, so dead storages never accumulate into work. A periodic
  compaction (only when a nil slot is encountered) keeps `storages` from growing
  unbounded; it runs off the hot path.

`awake` (Cycle.swift:203) likewise answers from `!pending.isEmpty || stirring`
rather than scanning storages.

## StateImage carries lanes, not bytes

`HostStorage` (Carried/HostStorage.swift:8) stores `image`/`published`/`pending`
as `[UInt8]`, and every read/write converts between bytes and lanes byte by byte
(StateImage.swift:9/39/59 — eight appends per lane on write, eight shifts per
lane on read). `crossing()` (HostStorage.swift:66) copies the whole published
array on every inherited/custom read.

Store lanes directly:

```text
  HostStorage   var image: [Double], published: [Double], pending: [Double]?
                dirty: UInt64    // lane bitmask, unchanged meaning
```

- `lay` compares lane by lane. Because the current byte compare is deliberately
  **bit-exact** — the comment "so -0.0 and a NaN are what they are"
  (HostStorage.swift:94) — the Double compare must use `bitPattern`, not `!=`:

  ```swift
  if slot[lane].bitPattern != value[lane].bitPattern { slot[lane] = value[lane]; moved |= bit(of: lane) }
  ```

  `!=` would fold -0.0/0.0 and make NaN differ from itself, changing when a lane
  is judged dirty and over-notifying the host. `bitPattern` keeps the exact
  semantics at one compare instead of eight.
- `read`/`write`/`told` (Cycle.swift:69/79/105) take and give `[Double]`.
- `crossing()` returns the published lanes, and for `.inherited`/`.custom` lays
  the law lanes in place; a copy is still made when the law rewrites lanes, but
  it is a `[Double]` copy (÷8 the bytes) and only on the law-bearing door.
- Bytes exist **only** at the wire boundary: `HostBoundary` serialises
  `[Double] → [UInt8]` when it talks to the platform host and parses back on
  report. That call surface — `whole(_:)`, the `bytes:` parameters across the
  boundary — is the only place `StateImage.bytes(of:)`/`carried(of:)` survive.

This is the widest of the three changes because `[UInt8]` flows through the
host boundary today; it lands after the epoch and CycleBoard work, which are
independent and smaller-blast-radius.

## Order of work and risks

1. Epoch dirty mark — Core first (`affectedNodes` → per-node `isDirty`), then the
   mirror on Host (`frameMounts`). Shared `DirtyEpoch` type. Risk: a change made
   *during* a render (the differ writing a state) must bump `dirtyEpoch` to the
   next epoch so the following frame sees it; today `renderHost` already re-arms
   a frame when a write lands mid-render, so the write path must set
   `dirtyEpoch = epoch` (current) and rely on the epoch bump at consume time.
2. CycleBoard `pending` set + engine `place` dictionary. Risk: `place` must be
   rebuilt whenever `engines` is sorted (arm/rearm).
3. StateImage lanes. Risk: bit-exact compare (above) and every boundary call
   site; gate behind the benchmark A/B.

Each step is A/B'd against the 负责人's `apps/PerfBenchmark` on frame rate, node
count touched per frame, and CPU. Steps 1–2 are algorithmic (no behavior
change); step 3 is a representation change and the only one that can alter
dirty-detection timing, so it carries the `bitPattern` test.
