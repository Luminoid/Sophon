# Brewfile — Homebrew dependencies for local development.
# Install all: `brew bundle`
# Add a tool:  `brew bundle add <name>`

# Pins document the minimum compatible version. `brew bundle`
# installs the latest, so adopters with newer versions are fine;
# the comment is the contract for `brew unlink && brew install`
# only if you're debugging a tool that worked on an older release.

brew "swiftlint"   # 0.59+
brew "swiftformat" # 0.62.0+ (CI pins 0.63.1 in .github/workflows/ci.yml)
brew "xcodegen"    # 2.46+ (generates Example/SophonExample.xcodeproj; CI pins 2.46.0, and
                   # `make check-project` compares byte for byte, so an older one fails it)
