# ZIP writing

The caller selects the compression policy for each file. A mixed archive can store files that the caller knows are already compressed.
Those files bypass Deflate and its temporary buffer. The default tries normal Deflate on non-empty files and keeps the result only if it saves space.
An explicit level keeps ZIP method 8 even if the Deflate stream grows. Empty files always use method 0.

All policies share the writer path for CRC-32, permissions and offsets. The policy changes only the compression method and file data.

The Deflater owns its LZ77 search budget so concurrent streams can use different levels. Fast checks up to 8 candidates per position.
Normal keeps the existing limit of 64. Maximum checks up to 256 to reach older matches hidden behind competing prefixes.
All levels keep the same window, greedy match selection and block encoding. A longer search can improve matches but does not guarantee a smaller stream.

The [test corpus](../../../tests/archive/archive_test.fm) repeats 256-byte patterns over four byte values.
Random bytes between copies share their three-byte prefixes. The benchmark uses the same generator and raw Deflate.
Times are the best of five CPU times on a Xeon E-2388G with an optimized build.

- With 512 groups and about 24 competing prefixes per pattern, 8 candidates saved 9,110 bytes over 4 for 5.6 ms more.
  At 16 candidates, the next 10,712 bytes cost 14.7 ms more. Fast stops at 8.
- With 128 groups and about 160 competing prefixes per pattern, 256 candidates saved 12,411 bytes over 128 for 223 ms more.
  At 512 candidates, the next 4,404 bytes cost 555 ms more. Maximum stops at 256.
