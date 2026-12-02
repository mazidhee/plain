#!/bin/zsh
# Makes the account you signed up with Rakazo's admin (needed to add Plain as a tool server). Rakazo here
# has no mail sender, so it can't send the "verify your email" link; this marks the email verified instead.
# Quit and reopen Rakazo.app afterwards.
set -e
PATH=/Applications/OrbStack.app/Contents/MacOS/xbin:/opt/homebrew/bin:/usr/local/bin:$PATH
env=$HOME/Documents/code/rakazo/.env
q() { docker exec rakazo-dev-postgres psql -U rakazo -d rakazo -tA -v email="$2" -c "$1"; }
emails=$(q 'select email from "user" order by "createdAt"')
[[ -z $emails ]] && { echo "No account yet: sign up in Rakazo first."; exit 1; }
email=${1:-$(echo $emails | head -1)}
echo 'update "user" set "emailVerified" = true where lower(email) = lower(:'"'"'email'"'"');' | docker exec -i rakazo-dev-postgres psql -U rakazo -d rakazo -tA -v email="$email" >/dev/null
sed -i '' "s/^RAKAZO_ADMIN_EMAILS=.*/RAKAZO_ADMIN_EMAILS=$email/" $env
echo "$email is now the admin. Quit Rakazo (⌘Q) and open it again."
