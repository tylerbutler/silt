# silt — Fluid Framework git-object primitives

# === ALIASES ===
alias b := build
alias t := test
alias f := format
alias l := check
alias c := clean

# Default recipe
default:
    @just --list

# === STANDARD RECIPES ===

# Compile the project
build:
    trellis run build --target all

# Run tests on Erlang and JavaScript (Node.js)
test:
    trellis run test --target all

# Format code
format:
    trellis run format

# Check formatting without changing files
format-check:
    trellis run format --check

# Type-check the project
check:
    trellis run check --target all

alias lint := check

# Build API documentation
docs:
    trellis run docs

# Remove build artifacts
clean:
    trellis run clean

# Full validation workflow (never rewrites source files)
ci: format-check check test build

alias pr := ci
