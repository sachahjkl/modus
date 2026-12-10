# The audio graph

The sound service holds one audio graph. The graph is a set of nodes and the directed links between them. It follows the model of PipeWire: a node is one place where audio is made, played or kept, and a link is one flow of frames between two nodes. The timed stream ([timed_stream.md](timed_stream.md)) stays the way a client gives frames to the service. The graph decides what the service does with them.

The pure engine is the contract package `modus:contract/sound_graph`. It allocates nothing and calls no kernel operation. The service in `src/modules/system/sound` owns one `Audio_Graph` and one thread that touches it.

## The constraints

- The mixer runs once for each period of the device, 480 frames, 10 ms. It allocates nothing and takes no lock.
- A change of volume never makes a click that the mixer adds: the gains are Q16 numbers, and the saturation has no corner.
- No sum wraps. A sum of streams past the full scale bends toward the full scale and never passes it.
- A client reads the graph as numbers and names only (`Graph_Snapshot`). It holds no pointer into the service.
- The graph has a fixed size: 32 nodes and 64 links. A request past that is refused with `Graph_Full` or `Links_Full`.

## The nodes

| Class | Meaning | Example |
|---|---|---|
| `Sink` | An output. Hardware, or the virtual `Null Sink` that drops its frames. | `VirtIO Sound Output` |
| `Source` | A capture device, or the monitor of a sink. | none yet |
| `Stream_Output` | The playback stream of one application. | `playback`, `test tone` |
| `Stream_Input` | The capture stream of one application. | none yet |

Each node has these properties:

- `id`: a `u32` from 1. The id of a removed node is not used again.
- `name`: 32 bytes with a zero at the end.
- `media_class`: one of the four classes.
- `channels`: 1 to 8, and the `channel_map` that follows from the count: 1 Mono, 2 Stereo, 3 2.1, 4 Quad, 5 and 6 5.1, 7 and 8 7.1. A node with fewer channels than its map reads the missing channels as silence.
- `sample_rate`: in hertz.
- `volume_percent`: 0 to 150, 100 by default. The volume is a gain, so 150 amplifies.
- `balance`: -100 (left only) to +100 (right only).
- `muted`.
- `state`: `Idle` (no frame in the last period), `Running` (frames in the last period), `Suspended` (a person paused the node: the mixer skips it).
- `peak_l`, `peak_r`: 0 to 32767. The peak of the last period, with a decay of one eighth for each period of silence. It is the VU meter.

## The links

A link goes from a `Stream_Output` to a `Sink`, or from a `Source` to a `Stream_Input`. A link has one more bit, `automatic`.

- The first sink that the graph gets is the default sink. The first source is the default source.
- A new stream gets an automatic link to the default device of its class. A stream that is added before any device is linked when the device appears.
- If a person changes the default (`set_default_sink`), each automatic link moves to the new default at once, in the same period. The live stream does not stop.
- If a person adds a link (`link_add`) or calls `reroute_stream`, the stream is pinned: its automatic link goes away, and a later change of the default does not move it.
- If the default device is removed, the node with the lowest id of the same class becomes the default.

## The mixer

`mix_graph_period(graph, sink, inputs, out)` renders one period of one sink as interleaved stereo signed 16-bit samples.

1. A stream is mixed if it links to the sink, it is not muted, it is not `Suspended`, and `inputs` holds a buffer for it.
2. The stream is downmixed to left and right. A mono stream plays on both sides. Stereo and 2.1 take the first two channels. For 4, 5.1 and 7.1 the front channels have the weight 1, and the center, rear and side channels the weight 0.707, in Q16, normalized so that a full-scale frame stays near the full scale. The LFE channel is not mixed into stereo.
3. The gain of the stream is `stream_volume × stream_balance`. The sum of all streams then gets `sink_volume × sink_balance`.
4. The soft saturation bends the sum. Up to 24576 it is the identity. Above, the slope falls from 1 to 0, and the result stays in [-32767, 32767].
5. A muted sink gives silence. The meters and the states of the sink and of each stream are updated.

The volume of a stream and the volume of its sink multiply. The master volume of the settings page is the volume of the hardware sink.

## The service

The service holds the sink `VirtIO Sound Output` and the sink `Null Sink`. The service runs only when the device exists, so `VirtIO Sound Output` is always the first sink. If a person makes the `Null Sink` the default, the service renders into the Null Sink and gives the device silence. A machine with no sound device starts its clients without sound handles ([missing_hardware.md](missing_hardware.md)): there is no service and no graph.

The client of the stream ring is one `Stream_Output` node, added at `Attach`. Its frames go through `period_fill`: the records of the ring are copied into a stage, and the graph writes the bytes that the device reads.

The master volume and the mute come from the settings page when the process maps it. The service waits on `change_count` of the page. A control export that changes the hardware sink wins until the next change of the page.

### The control exports

The service serves its exports in its own loop (`system.service_run`), so a call never meets a half change.

| Export | Arguments | Result |
|---|---|---|
| `list_nodes` | table `[]Node_Snapshot` | count of nodes |
| `list_links` | table `[]Link_Snapshot` | count of links |
| `set_node_volume` | node, percent | 1 |
| `set_node_mute` | node, muted (0 or 1) | 1 |
| `set_default_sink` | node | 1 |
| `link_nodes` | source, destination | 1 |
| `unlink_nodes` | source, destination | 1 |
| `play_test_tone` | none | 1 |

A list is open to each caller. A change needs a caller that acts for the principal. `settings` calls the exports. The tray of the compositor can call them too, with the grant `Connect` to `sound`.

### Clients

Today the root service starts one sound device service for one client, and the service ends with that client (`driver_start`, "one service for one device"). A second client starts without sound handles. The graph and the exports are ready for many streams: the mixer takes a list of stream buffers, and the graph holds 32 nodes. What is missing is the root service: it must give each client a ring of the running service, and it must give the service a service ring (the slot `GRANT_SERVICE` is the slot `GRANT_BAR` in the layout of a device service). Until then, the exports run only if a context gives the service ring, and the roadmap holds the work.

## The refused forms

- A graph in the kernel. The kernel carries no sample.
- A mixer with floating-point arithmetic. A host test must give the same bytes on each machine.
- A lock in the mixer. One thread runs the mixer and the exports.
- A hard clip. It makes a corner that a listener hears. The soft saturation has none.
- A per-application gain that is only in the client. The volume of a stream is a property of its node, so the tray and settings change it for each client.

## Tests

`src/library/modus/contract/sound_graph/sound_graph_test.fm` checks the routing and the re-routing, the refusals, the mono upmix, the downmix of 5.1 and 7.1, the volume, the balance, the mute, the saturation, the meters, the chunk edges of the mixer and the snapshot.
