# Produce the offline first chapter from getBible v2, preserving verse text.
if .abbreviation != "kjv" or .book_nr != 43 or .chapter != 3 or (.verses | length) != 36
then error("Expected KJV John 3") else . end |
[.verses | to_entries[] |
  if .value.chapter != 3 or .value.verse != .key + 1 or
     (.value.text | type != "string" or length == 0)
  then error("Invalid KJV John 3 verse") else {id:.value.verse, text:.value.text} end]
