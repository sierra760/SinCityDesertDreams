# Cloud city saves

Apple cloud saves keep a city's latest continuation and its last manual save
available across configured macOS and iOS builds. Local Save succeeds without
waiting for the network. The portable `.sc2d` format remains version 2; account
identity, cloud ancestry and synchronization receipts live outside that file.

## Availability and preferences

The macOS App Store and iOS presets enable `apple_cloud/enabled` through the
`apple_store_icloud` export feature. The project defaults to local saves
elsewhere. The native adapter also requires the cloud flags sealed into the
main application and valid platform signing. Editor, headless, unsupported
platforms and the iOS simulator cannot use the transport. The `icloud_saves`
preference defaults to true when iCloud is available and can be changed in
Options. Turning it off retains existing cloud copies and local saving works
offline.

While synchronization is unsupported or off, the cloud session does no capture,
copy or validation work: ordinary saves and recovery behave as plain local
files. The open city and any save made meanwhile join the library when
synchronization is turned on. A suspension recovery copy remembers its named
save destination in a small local note (path and hash) so a reopened recovery
keeps it without the journal.

The transport uses the private CloudKit database in the configured shared
container. It does not use a public database, Game Center, analytics or a
publisher-operated save server. Account and network availability can change
while the application is running; synchronization status is separate from a
successful local save.

## Components and ownership

- `CloudSaveSession` connects ordinary city loading, manual saves, discard,
  foreground checkpoints and application recovery to the cloud library.
- `CloudSaveStore` owns immutable validated payloads, the atomic journal,
  installation identity, account-separated libraries and recovery receipts.
- `CloudSaveCoordinator` schedules account checks, inventory, transfers,
  conditional writes, retries and publication of accepted results.
- `CloudSavePolicy` chooses reconciliation actions from ancestry and content.
- `AppleCloudPlatform` validates requests and completions on the Godot thread.
  The native `SCDDAppleCloud` bridge performs asynchronous CloudKit transport.

Each request carries an identifier, operation and account epoch. Stale or
cancelled completions cannot update a replacement account's library. The
native side handles Foundation values in callbacks; Godot values are created
when the main thread drains completions. Generated staging files belong to the
transport; cleanup does not remove source payloads or personal save files.

## Save identity, conflicts and recovery

A slot has a random UUID and each revision has a separate random commit UUID.
Conditional writes use the server's actual system fields and change tag with
`CKRecordSaveIfServerRecordUnchanged`. Device timestamps never select a winner.
Divergent work is preserved as branches rather than silently overwritten.

A continuation and a manual save serve different purposes: the continuation
keeps recent play, while the manual asset retains the explicit save baseline.
Choosing Don't Save drops only the current session's changes. A slot that has
not changed since it was opened is left alone. A slot that existed before the
session returns to the state it was opened in. A slot created during the
session returns to its manual save, or, with no manual save and nothing
acknowledged by the server, records a tombstone. If the player then cancels the
Load, New or Import dialog and returns to the same city, the discard is undone
and checkpoints resume. Saving As onto a name another city has reserved moves
that reservation to a free name instead of taking the other city's slot.
Unresolved branches remain available and cloud slots have no automatic expiry.

An inventory answer can be older than a save this device sent while waiting for
it. Records of slots with such a save are fetched again before anything is
compared with them, so a device never mistakes its own earlier revision for
another device's work. After a branch, the original slot takes the server's
record, and its bytes, once.

Opening a cloud slot keeps its named file as the save destination while that
file is absent, holds the slot's manual save, or still holds an earlier one
that another device has moved past. Any other bytes were saved outside the
slot, for example while synchronization was off, and Save asks for a name.

For an existing cloud session with synchronization off, a cancellable Don't Save
stays local to the session until another city replaces it. That choice must reach
the journal before New, Load, Import or Close City can release the current city.
A journal failure keeps the city and its save destination open, reports the failure and permits
retry. Cancelling the leave keeps the edited checkpoint without journal work.

Application suspension stores local recovery bytes with a journal-owned receipt
binding the exact path and hash to its captured owner, conditional generation
and manual baseline. Recovery continues that identity only with pending-commit
or acknowledgement proof. A later local or remote head is preserved and older
work becomes a separate branch. Foreign-owner recovery waits for that account;
missing or invalid receipts retain personal recovery behavior. When sync has
already moved exactly the captured work to a branch, recovery goes on in that
branch instead of making another.

Rotating autosaves stay on the device. The autosave ledger
(`user://autosaves/saved.json`) ties each one, by the hash of its bytes, to the
owner and slot it was written for, that slot's local generation, and how many
versions from other devices had arrived. Opening an autosave goes on in that
slot, or in the branch its work moved to, when no other device has changed the
slot since and this device has not gone on there. Both are counted, not read
from clocks: a branch belongs to a copy only when no version arrived between
the two, and content put back by Don't Save or by going back to the last save
counts as made when it was first written. Otherwise the
autosave starts a slot of its own, both versions are kept, and Save asks before
it replaces the named file they shared. The background copy has the same
record, written before the copy itself, for an app closed between the two; the
regular and the fallback copy have one each. The ledger also notes which bytes
of the named save a copy went on from, so it counts as the later one while that
save is unchanged. The
single yearly backup of earlier versions has none and starts a personal
session. Ledgers and journals without these facts open as before.

The title's Continue offers the later of a local copy and the versions in its
slot and branches. Clocks are compared only for versions that went separate ways
and for one still downloading. This only chooses what to open and
never discards the other version. The offer is worked out again when sync
finishes behind the title, and a later version still downloading opens Load City
to wait for it. Until the account is verified after a launch, only the account
recorded with the copy is read; a different verified account never sees it.

A background copy replaced by another city's is set aside with the autosaves
and keeps its named save. It is left out when it held nothing that save lacked or
is there already, and it stays where it is while the open city's own copy goes to
the fallback file. When a city is saved over another city's file, the other
city's copies with later progress stop counting as copies of that name and are
offered as a city without a named save.
When the autosave folder is full, copies a later save has overtaken go first and
the rest count as spare copies of their city.

Load City leaves out a slot that has no checkpoint or manual save yet; the slot
itself is kept.

## Cloud record and data inventory

The private custom zone is `SCDDCloudSavesV1` and its record type is
`SCDDCitySaveV1`. A record's name is its slot UUID.

| Field | Type | Contents |
| --- | --- | --- |
| `commit_id` | String | Revision UUID |
| `continuation_sha256` | String | Continuation hash, or empty when absent |
| `manual_sha256` | String | Manual-save hash, or empty when absent |
| `tombstone` | Int64 | Deletion/discard marker |
| `metadata` | Bytes | Bounded JSON display and version metadata |
| `continuation` | Asset | Optional immutable validated `.sc2d` continuation |
| `manual` | Asset | Optional immutable validated manual `.sc2d` save |

Display metadata includes city/mayor names, date, population, funds, stage,
saved time and actual application save version. It also contains schema version,
a random installation UUID, a coarse platform label and an optional conflict
origin slot UUID. Paths are removed before upload. CloudKit supplies record
identifiers, change tags, timestamps and system fields. Local account identity
is a container-scoped hash; raw account identity and save contents are not logged.

The save assets include city/mayor names, terrain, layout, facilities, custom
signs and street names, simulation and financial history, gameplay state and
saved mod progress when present. Local synchronization journals retain parent
archives, change tokens and account-separated state outside portable saves.
If the private zone disappears (CloudKit reports it missing), it is created
again and inventory restarts from an empty cursor; pending work on this device
then uploads normally. If the player deleted this game's iCloud data in
Settings, the zone is not recreated automatically, because that would upload
again the data they chose to remove: syncing pauses, recorded per account so a
relaunch keeps the pause, Load City says the iCloud saves were deleted, and
local saves keep working. Turning iCloud saves off and on again is the consent
that lets the next verified account recreate the zone. A save or download whose
record no longer exists is resolved by fetching the authoritative record, not by
retrying the request.

Turning synchronization off does not delete cloud data. The application makes
no end-to-end encryption or Apple retention guarantee.

## Bounds and scheduling

Changed foreground play checkpoints every 60 seconds; a visible library refreshes
every 30 seconds. There is one upload lane and one download lane. Each asset is
limited to 64 MiB (67,108,864 bytes), inventory pages to 256 records/deletions,
metadata to 64 bounded scalar entries, and opaque server archives to 1 MiB.
Payloads are size/hash/format validated before publication. Opening a
library checks each payload's size and SHA-256 against its journal descriptor
rather than decoding it; a payload whose descriptor exists was format-validated
when it was copied, and decoding for metadata happens on use. A manual save
identical to its continuation shares one payload file. Load City lists local
saves from their headers, so a save with a damaged body is still listed.
Personal saves are migrated once per verified account epoch and afterwards only
when a file changes. Signed-out, quota and permission failures back off up to
15 minutes (other failures up to 60 seconds); foregrounding, opening Load City
or saving can retry sooner, at most once a minute and never before a
server-requested delay. Downloaded assets
must match the requested remote revision before becoming usable local copies.

## Native build support

The original bridge source, offline injected-operation harness, pinned binding
revision and build command are documented in
[`native/apple-cloud/README.md`](../../native/apple-cloud/README.md). Installed
runtime libraries target universal macOS 12.0 and arm64 iOS 17.0; their binding
license is included beside both source and runtime resources.

`tools/prepare_apple_cloud_macos_template.py` prepares a separate verified Godot
Mac template with a strong CloudKit load command in both main-executable slices.
It bounds ZIP and Mach-O structures, preserves existing payloads and writes a
hash manifest. It does not sign an application; intermediate signatures become
stale and normal export/signing must follow before use.

`tools/check_apple_cloud_export.py` checks the store export configuration or an
actual signed product. It inspects the packaged settings, native architecture,
main-executable framework linkage and signing contract. Its Python tests use
synthetic packages and template structures. Source checks, product inspection
and actual account/device behavior establish separate properties; a source
pass does not enable cloud support or establish release acceptance.
