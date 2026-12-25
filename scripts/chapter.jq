# Produce the offline first chapter from getBible Bible v3, preserving verse text.
if .abbreviation != "kjv" or .book_nr != 43 or .chapter != 3 or (.verses | length) != 36
then error("Expected KJV John 3") else . end |
[.editorial[]? | select(.type=="paragraph") | .start] as $starts |
[.verses[] | .verse as $id |
  (reduce (.tokens[]?.lemma.strong[]? | select(test("^[GH][0-9]+$"))) as $code
     ([]; if index($code) then . else . + [$code] end)) as $codes |
  {id:$id, text:.text}
    + (if .paragraph or ($starts|index($id)) then {paragraph:true} else {} end)
    + (if ($codes|length)>0 then {strongs:$codes} else {} end)]
