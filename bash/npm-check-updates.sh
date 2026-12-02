alias npckw='pnpm dlx npm-check-updates \
  --color \
  --install always \
  --interactive \
  --format group,repo \
  --root \
  --cooldown 7 \
  --workspaces \
  && pnpm audit --fix=update'
alias npck='pnpm dlx npm-check-updates \
  --color \
  --install always \
  --interactive \
  --format group,repo \
  --cooldown 7 \
  && pnpm audit --fix=update'