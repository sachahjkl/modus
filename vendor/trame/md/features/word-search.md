# Word search

The query changes with input. A row changes when the data source updates. Keep their lifetimes separate.
Split and lowercase the query once, then compare it with lowercase fields without allocating.
Keep fields separate so a quoted phrase cannot span two columns.
One-off matches use the same matcher. An empty query never needs to inspect the fields.
