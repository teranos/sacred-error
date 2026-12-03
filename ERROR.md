# The Sacred Error Axiom

**An Error is a first-class primitive — one typed value that crosses every
layer of the system unchanged.** It gets the architectural treatment any
entity gets: its own module, its own render path, its own CSS surface, its
own contract for how it crosses a boundary.

Errors are sacred. Never collapsed, dropped, swallowed or suppressed. They
land in front of the user, contextually, at the point of interaction.
