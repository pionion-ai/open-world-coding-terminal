# The crew

Token Heist's commits are credited to its flamingo crew, the characters from the
launch splash. They are fictional: mascots, not people or GitHub accounts.
Their addresses use the reserved `.invalid` domain, so they can never belong
to anyone. The person who actually pushed each commit is recorded as its
committer.

| Crew member | Seen in | Address used in commits |
|---|---|---|
| Flo the Flamingo | The boss in sunglasses; rides the scooter in "The Crew" | `flo@sundown.invalid` |
| Goldie | "The Locals": gold chain, slicked-back feathers, down on one knee | `goldie@sundown.invalid` |
| Bucket | "The Locals": the friend in the bucket hat | `bucket@sundown.invalid` |
| Pouch | "The Locals": the friend with the waist bag | `pouch@sundown.invalid` |
| Lady Tayelet | "The Locals": the elegant one in the sun hat, unimpressed | `lady@sundown.invalid` |
| Sprint | "The Athlete": never skips beach day | `sprint@sundown.invalid` |
| Byte | "The Crew": the chick with the helmet and laptop | `byte@sundown.invalid` |
| Wrench | "The Crew": the chick with the wrench | `wrench@sundown.invalid` |

To credit the whole crew on a commit, author it as one member and add the
rest as co-authors:

```sh
git commit --author="Flo the Flamingo <flo@sundown.invalid>" -F message.txt
```

with lines such as `Co-authored-by: Sprint <sprint@sundown.invalid>` at the
end of the message. `scripts/crew-commit.sh "message"` does this for you.
