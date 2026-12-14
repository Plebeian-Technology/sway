---
lat:
  mode: explanation
---

# Organization routes

Organization routes are declared once, with membership and position actions nested under the organization path.

## Organization routes are declared once with nested actions

[[config/routes.rb]] declares the top-level organizations resource once and nests membership, position, and position-change actions beneath it.

A duplicate standalone declaration created conflicting index, show, and create routes. The top-level update handles [[organizations-controller#Editing a shared organization|admin name and scope edits]].
