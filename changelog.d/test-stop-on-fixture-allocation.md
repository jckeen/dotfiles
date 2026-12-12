## 2026-12-12 — test: stop review-and-push tests on temporary directory failures (#907)

- The review-and-push suite now exits when `mktemp -d` fails. Previously,
  an empty fixture path could let `git -C ""` change the caller's checkout.
