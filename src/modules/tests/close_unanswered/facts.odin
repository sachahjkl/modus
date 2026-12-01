package close_unanswered

// The log facts of close_unanswered (src/md/features/log_facts.md).

// The window shows its first picture.
@(log_fact = "close_unanswered: the window is shown, with a change that it never keeps")
Shown :: struct {}

// The principal closed the window: this window never answers, so the
// compositor stops it at the bound.
@(log_fact = "close_unanswered: the close is asked, and this window never answers it")
Close_Not_Answered :: struct {}
