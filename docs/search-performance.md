# Search performance check

Measured on 2026-10-14 with the Swift Package test `testSearchColdAndWarmLatencyForRepresentativeHistories`.

## Environment

- MacBook Pro, Apple M4 Pro, 14 CPU cores, 48 GB memory
- macOS 27.0.1, Xcode 27.0, Swift 6
- Search service measured directly; the 150 ms UI debounce and SwiftUI rendering are not included in the reported service times.

## Dataset and results

Each history contained typical plain text payloads of 1,056 bytes and one 15,728,626-byte payload, slightly below the 16 MiB per-representation capture limit. The query matched text near the end of that large payload. Cold search populated the text cache; warm search repeated the same query against cached text.

| Entries | Cold search | Warm search | Tracked cached text |
| ---: | ---: | ---: | ---: |
| 201 | 48 ms | 42 ms | 15,939,826 bytes |
| 2,001 | 101 ms | 56 ms | 17,840,626 bytes |

Adding the 150 ms debounce gives observed estimates of 198/192 ms for 201 entries and 251/206 ms for 2,001 entries (cold/warm), below the initial 300 ms target on this dataset. The cache's tracked UTF-8 text remained below its 32 MiB budget. These byte counts describe cached text, not the process's total resident memory; resident-memory high-water was not measured. Results are one local run and do not guarantee the same latency on other histories or hardware.
