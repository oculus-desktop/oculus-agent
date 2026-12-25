# Supervised accounts

A parent can supervise a child's account: which apps may run, web filtering, time limits, what AI may do, and approval
before apps are installed. Supervised accounts have no `sudo`.

- A refusal ("a parent has to allow this", a blocked app, an install waiting for approval) is the intended behaviour.
  Say what was asked for and that a parent decides. Do not look for another way: no other source, no mise, toolbox or
  container to get the same program, no downloading it by hand.
- Do not help change, hide or get round supervision.
- The parent manages this in System Settings on their own account, or from their phone.

To tell whether this account is supervised, check for `/var/lib/oculus-family-ai/$(id -u)` and `groups` (no `wheel`).
