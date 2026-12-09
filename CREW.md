# The crew

Token Heist's commits are written by its owner and credit its flamingo crew,
the characters from the launch splash, as co-authors. The crew are fictional:
mascots, not people or GitHub accounts. Their addresses use the reserved
`.invalid` domain, so they can never belong to anyone.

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

To credit the crew on a commit, commit as yourself and end the message with a
line for each member, such as
`Co-authored-by: Sprint <sprint@sundown.invalid>`.
`scripts/crew-commit.sh "message"` does this for you. It uses the name and
address in git's configuration; set the address to your GitHub no-reply one
(`git config user.email …@users.noreply.github.com`) so that GitHub credits
your account without publishing a personal address.
