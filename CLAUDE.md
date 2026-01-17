# Claude, Code Thyself Development Guide

## CORE VISION - READ THIS FIRST

**'Claude, Code Thyself' (CCT) is a truly self-improving AI agent.** The agent can modify ALL of its own code, including the Anthropic Agent SDK itself.

### What "Self-Improving" Actually Means

This is NOT just an agent that writes application code. The agent can modify:

1. **Its own application code** (`/home/agent/dev/src/`)
2. **Its own tests and benchmarks** (`/home/agent/dev/tests/`, `benchmarks/`)
3. **THE ANTHROPIC SDK ITSELF** (`/home/agent/dev/sdk/`)

The agent modifies `@anthropic-ai/sdk` - the base Anthropic API library that provides:
- API client for Claude models
- Streaming response handling
- Tool/function calling infrastructure
- Message and conversation management

**Note**: This is NOT `@anthropic-ai/claude-agent-sdk` (which is a bundled runtime). The base SDK (`@anthropic-ai/sdk`) has full modular TypeScript source that the agent can modify.

### Architectural Philosophy: Implement Patterns, Not Dependencies

**The goal is NOT to recreate claude-code.** It's to enable the same types of behavior and then experiment on top of that.

There are four relevant pieces in the Anthropic ecosystem:

| Component | Description | Source Available? |
|-----------|-------------|-------------------|
| **Claude (LLM)** | The model itself, accessed via API | N/A |
| **@anthropic-ai/sdk** | Base TypeScript library for API access | Yes (npm) |
| **claude-agent-sdk** | Higher-level agent framework (loops, tools, hooks) | Largely minified |
| **claude-code** | The CLI product | Fully minified |

**Our approach:**

1. **Understand** what claude-code/agent-sdk provides (agent loop, tool execution, hooks, subagents, memory)
2. **Implement** those patterns ourselves in `agent-runner.ts` using only `@anthropic-ai/sdk`
3. **Let the agent extend** those implementations over time

This gives us:
- **Full source control** - no dependency on minified/closed code
- **True self-improvement** - the agent can modify ALL of its runtime code
- **Experimentation** - we can extend beyond what claude-code does

**What we've implemented so far:**
- Tool execution (Bash, Read, Write, Edit, Glob, Grep)
- The agent loop itself (message handling, streaming, turn management)
- Subagents (file-based coordination with status/result files)

**What we're implementing next:**
- Memory integration (implementing the patterns claude-mem uses with claude-code)

This is why `agent-runner.ts` exists - it's our implementation of agent patterns, not a wrapper around claude-agent-sdk.

The agent can:
- Improve API client behavior
- Optimize streaming handling
- Enhance tool calling infrastructure
- Fix bugs in request/response handling
- Add new client features

**Git-based SDK Management:**
```bash
# Agent's SDK is copied from npm to local directory with git tracking
~/dev/sdk/
├── .git/              # Local git for tracking agent modifications
├── src/               # TypeScript source (modifiable)
├── core.js            # Compiled modules
├── streaming.js
├── resources/         # API resource definitions
└── package.json

# Agent commits local improvements:
cd ~/dev/sdk && git add -A && git commit -m "Improved streaming handling"

# To update from upstream npm (admin process):
# 1. npm pack @anthropic-ai/sdk (download latest)
# 2. Extract to temp location
# 3. diff against local sdk/
# 4. Merge changes, preserving agent modifications
```

### The Two-Layer Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│  TRUSTED LAYER (cct user - IMMUTABLE to agent)                  │
│                                                                  │
│  This layer CANNOT be modified by the agent. It exists to       │
│  prevent the agent from "bricking" itself.                      │
│                                                                  │
│  Contains:                                                       │
│  - CCT daemon (monitor, spawn, rollback, health-check)          │
│  - Core tools (heartbeat, progress, features, git-safe, etc.)   │
│  - claude-mem worker (memory/context persistence)               │
│  - Local origin repo (bare git)                                 │
│  - Configuration and prompts                                    │
│                                                                  │
│  Location: /opt/claude-code-thyself/ (owned by cct)             │
├─────────────────────────────────────────────────────────────────┤
│  AGENT LAYER (agent user - FULLY MUTABLE)                       │
│                                                                  │
│  The agent has COMPLETE control over this layer.                │
│                                                                  │
│  /home/agent/dev/                                               │
│  ├── src/           ← Agent's application code                  │
│  ├── tests/         ← Test suite                                │
│  ├── benchmarks/    ← Performance benchmarks                    │
│  ├── sdk/           ← @anthropic-ai/sdk source (from npm,       │
│  │                    git-tracked for agent modifications)      │
│  ├── memory-extensions/                                         │
│  └── postmortems/                                               │
│                                                                  │
│  The agent improves itself by modifying ANY of this code,       │
│  testing it, and committing working improvements.               │
└─────────────────────────────────────────────────────────────────┘
```

### The Self-Improvement Loop

1. Agent runs using its local copy of `@anthropic-ai/sdk` (sourced from npm)
2. Agent identifies improvements (to SDK, tools, or application code)
3. Agent modifies the code
4. Agent tests the changes
5. Agent commits working improvements via `git-safe`
6. Next session runs on the improved codebase
7. If something breaks, CCT rolls back to last known good state

### Why the Trusted Layer Exists

The trusted layer prevents the agent from permanently breaking itself:
- **CCT daemon** monitors agent health and can restart/rollback
- **git-safe** enforces safe git practices (can't push directly to main)
- **claude-mem** provides persistent memory across sessions
- **Heartbeat** ensures the agent is responsive

If the agent modifies its SDK in a way that breaks it, CCT rolls back code to the last working state.

### Safety Mechanisms in Detail

#### Heartbeat Status Modes

The heartbeat tool supports different status modes with varying timeout thresholds:

| Status | Timeout | Use Case |
|--------|---------|----------|
| `ok` | 10 min | Normal operation |
| `working` | 30 min | Deep analysis, complex tasks |
| `waiting` | 5 min | Waiting for external input |

```bash
# Before starting long work:
heartbeat update "working" "Analyzing SDK internals for optimization"

# When done:
heartbeat update "ok" "Analysis complete, implementing changes"
```

#### git-safe Test Enforcement

The `git-safe commit` command enforces that tests pass before allowing commits:

1. If SDK files (`sdk/*`) are staged → runs `npm test` in SDK directory
2. If project has a test script → runs `npm test` in project root
3. Commit is blocked if any tests fail

This prevents committing broken code that would crash future sessions.

#### Commit Stability Tracking

CCT tracks session stability per commit:

```
Session ends → record exit type and duration
  ↓
If crash or duration < 60s → increment restart_count for current commit
  ↓
If restart_count >= 3 → trigger rollback to last healthy commit
  ↓
If clean exit and duration >= 60s → mark commit as "healthy"
```

This automatically recovers from bad commits that pass tests but fail at runtime.

#### Rollback with Forensics

When rolling back, failed commits are preserved as tags for debugging:

```bash
# Before rollback:
A -- B -- C (HEAD, main)
          ↑ bad commit

# After rollback:
A -- B (HEAD, main)
      \
       C (tag: failed-20240114-143022-c1a2b3c)

# Agent can investigate:
git show failed-20240114-143022-c1a2b3c
git diff HEAD failed-20240114-143022-c1a2b3c

# Agent can retry with fixes:
git cherry-pick --no-commit failed-20240114-143022-c1a2b3c
# ... fix the issue ...
git-safe commit "Fixed: improved tool dispatch"
```

#### CCT CLI

The `cct` command provides a unified interface for managing the monitor and agent. It automatically runs as the cct user.

**Starting CCT (Interactive Mode)**:
```bash
cct start              # Enter interactive mode (auto-starts monitor)
```

This enters an interactive prompt (`cct>`) where you can control the agent and send messages.

**Interactive Mode Commands:**
| Command | Alias | Description |
|---------|-------|-------------|
| `status` | `s` | Show agent/heartbeat/session status |
| `agent-start` | - | Start the agent (detached background process) |
| `pause` | `p` | Pause agent (suspend heartbeat checks) |
| `resume` | `r` | Resume agent (if running and paused) |
| `agent-stop` | - | Stop the agent |
| `stop` | `q`, `quit` | Exit CCT (prompts about agent) |
| `help` | `h`, `?` | Show available commands |
| `<message>` | - | Anything else is sent as a message to the agent |

**Non-Interactive Commands** (run from shell):
```bash
cct status             # Show agent/heartbeat/session status
cct stop               # Stop monitor (prompts if agent running)
cct logs [-f]          # Show/tail CCT logs
cct agent-start        # Start agent directly
cct agent-stop         # Stop agent
cct agent-restart      # Restart agent
```

**Agent Modes:**
| Mode | When to Use |
|------|-------------|
| `normal` | Standard operation - uses orchestrator.md prompt |
| `initializer` | First run / fresh setup - uses initializer.md prompt |
| `recovery` | After CCT rollback - adds recovery context to prompt |

#### Viewing Agent Output

The agent runs as a detached background process. To view output:

```bash
# In a separate terminal, tail the transcript log
tail -f /var/log/claude-code-thyself/agent-stdout.log

# Or tail the session-specific log
tail -f /var/log/claude-code-thyself/sessions/<session-id>.log
```

#### Typical Workflow

```bash
# Terminal 1: View agent output
tail -f /var/log/claude-code-thyself/agent-stdout.log

# Terminal 2: Interactive control
cct start
> status                    # Check current status
> agent-start               # Start the agent
> Hello agent, please do X  # Send message to agent
> p                         # Pause (suspend heartbeat checks)
> r                         # Resume
> q                         # Quit (prompts about agent)
```

---

## Project Overview

'Claude, Code Thyself' (CCT) is a sandboxed, self-improving AI agent platform built on the Anthropic Agent SDK. The system allows an AI agent to safely modify and improve its own codebase (including the Agent SDK) while operating within strict security boundaries enforced by Unix permissions, network restrictions, and an external CCT process.

## Project Goals

1. **Turnkey deployment**: Anyone with a vanilla Ubuntu box can run a setup script and have a working CCT node
2. **Open source platform**: Published on GitHub with clear documentation at every step
3. **Implementor-defined goals**: The platform enables self-improvement; what the agent improves is up to each user
4. **Production-ready**: Real VM deployment with proper isolation and recovery mechanisms

## Development Environment

**IMPORTANT**: This repository (`/home/claude/claude-code-thyself`) is the DEVELOPMENT environment only.

- All code, scripts, and documentation are written here
- **DO NOT** run setup scripts or system-modifying commands in this environment
- Testing happens on a SEPARATE Ubuntu VM instance
- All admin scripts must support clean setup/teardown
- Tests must be idempotent where possible

## Technology Stack

- **Agent Runtime**: Custom `agent-runner.ts` built on `@anthropic-ai/sdk`
  - NOT using claude-agent-sdk or claude-code (see Architectural Philosophy above)
  - Implements agent patterns ourselves: tool execution, message loop, subagents
  - Agent can modify all runtime code
  - Tools implemented: Bash, Read, Write, Edit, Glob, Grep
  - Subagent support with file-based coordination
- **Memory Layer**: claude-mem worker with custom integration
  - Worker service on localhost:37777
  - SQLite + FTS5 for persistent storage
  - Integration via direct API calls from agent-runner.ts (not plugin hooks)
- **Base SDK**: `@anthropic-ai/sdk` (TypeScript)
  - Source available from npm
  - Agent can modify this too
- **Target OS**: Ubuntu 22.04+
- **Languages**: Bash (admin/tools), TypeScript (agent code, SDK)

## Configuration

### Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `CLAUDE_CODE_THYSELF_ADMIN_USER` | `ubuntu` | User with sudo privileges who runs setup scripts |
| `ANTHROPIC_API_KEY` | (required) | API key for Anthropic SDK |

### User Model

The system uses three users (two created by setup, one pre-existing):

| User | Purpose | Created By |
|------|---------|------------|
| `$CLAUDE_CODE_THYSELF_ADMIN_USER` | Runs setup scripts, has sudo privileges | Pre-existing (e.g., `ubuntu`) |
| `cct` | Owns trusted infrastructure, manages agent lifecycle | Setup script |
| `agent` | Runs Claude SDK instance, restricted permissions | Setup script |

**Note**: The admin user is NOT `root`. Setup scripts use `sudo` for privileged operations. This is more secure and matches typical cloud VM configurations.

## Repository Structure

```
claude-code-thyself/
├── CLAUDE.md                 # This file - development guide
├── README.md                 # Introduction - setup guide 
├── docs/                     # General documentation
│   └── sdk-reference.md      # SDK capabilities reference for the agent (what's available to implement, catch-up vs novel opportunities)
├── scripts/
│   ├── setup/                # One-time setup scripts
│   │   ├── lib/common.sh     # Shared functions
│   │   ├── 00-prereqs.sh     # Install system dependencies
│   │   ├── 01-users.sh       # Create cct and agent users
│   │   ├── 02-directories.sh # Create directory structure
│   │   ├── 03-clone-repo.sh  # Clone source repository (optional)
│   │   ├── 04-network.sh     # Configure firewall rules
│   │   ├── 05-limits.sh      # Set resource limits
│   │   ├── 06-agent-sdk.sh   # Install TypeScript SDK + claude-mem
│   │   └── setup-all.sh      # Master setup script
│   └── admin/                # Ongoing admin scripts
│       ├── sync.sh           # Sync origin.git from upstream
│       ├── agent-sync.sh     # Update agent's working copy
│       └── deploy.sh         # Deploy platform code to /opt/claude-code-thyself
├── cct/                      # CCT daemon scripts
│   ├── lib/cct-common.sh
│   ├── monitor.sh            # Main CCT loop
│   ├── spawn-agent.sh        # Agent spawner
│   ├── rollback.sh           # Git + memory rollback
│   ├── health-check.sh       # System health validation
│   └── alert.sh              # Notification system
├── tools/                    # Agent-accessible tools (execute only)
│   ├── lib/tool-common.sh    # Shared tool functions
│   ├── features              # Feature list CRUD
│   ├── progress              # Progress log management
│   ├── git-safe              # Git wrapper with guardrails
│   ├── benchmark             # Run benchmarks, record results
│   └── heartbeat             # Liveness signal
├── config/
│   ├── claude-code-thyself.conf.template  # Configuration template
│   └── prompts/              # Agent system prompts
│       ├── initializer.md    # First-run prompt
│       └── orchestrator.md   # Main agent prompt
├── systemd/                  # Optional systemd service files
│   ├── agent-cct.service
│   └── claude-mem.service
├── agent-template/           # Initial agent workspace template
│   ├── agent-runner.ts       # TypeScript agent runner script
│   ├── package.json          # Node.js dependencies (including SDK)
│   ├── tsconfig.json         # TypeScript configuration
│   ├── src/                  # Agent's application code
│   ├── tests/
│   ├── benchmarks/
│   └── postmortems/
└── tests/                    # Test scripts for the platform itself
    ├── setup/
    │   └── test-setup-scripts.sh
    └── tools/
        ├── test-heartbeat-progress.sh
        ├── test-features-gitsafe.sh
        └── test-benchmark.sh
```

## Implementation Plan

We will implement the system in phases, each building on the previous:

### Phase 1: Foundation ✓
- [x] Setup scripts (users, directories, permissions)
- [x] Configuration system
- [x] Repository sync scripts

### Phase 2: Tools Layer ✓
- [x] heartbeat tool
- [x] features tool
- [x] progress tool
- [x] git-safe tool
- [x] benchmark tool

### Phase 3: CCT Daemon ✓
- [x] monitor.sh (main loop)
- [x] spawn-agent.sh
- [x] rollback.sh
- [x] health-check.sh
- [x] alert.sh

### Phase 4: Memory Layer ✓
- [x] claude-mem plugin integration
- [x] Setup script for TypeScript SDK + claude-mem (06-agent-sdk.sh)
- [x] Worker service management scripts

### Phase 5: Agent Integration ✓
- [x] TypeScript Agent SDK setup
- [x] Agent runner script (agent-runner.ts)
- [x] spawn-agent.sh integration with SDK
- [x] Prompts (initializer, orchestrator)
- [x] End-to-end testing

### Phase 6: Documentation & Polish
- [x] Setup guide (see README.md)
- [ ] Troubleshooting guide
- [ ] Contributing guide
- [ ] Example agent goals

## Development Workflow

### Orchestrator-Subagent Model

**Claude (Orchestrator)** manages the project at a high level:
- Tracks overall progress across phases
- Delegates implementation tasks to subagents
- Reviews completed work when tests pass
- Makes architectural decisions
- Maintains context continuity across `/compact` boundaries

**Subagents** handle implementation using TDD:
1. **Write tests first** - define expected behavior
2. **Write code** - implement to pass tests
3. **Run tests** - verify implementation works
4. **Report back** - only when all tests pass

This model:
- Reduces orchestrator token usage
- Ensures quality through TDD
- Allows parallel work on independent components

### Context Recovery

To survive `/compact` and context window boundaries, we maintain:

1. **`CLAUDE.md`** (this file) - Core vision and current state
   - The CORE VISION section at the top is critical
   - Implementation plan shows what's done/in-progress

2. **Todo list** - Active task tracking within a session

3. **Git commits** - Each working increment is committed with clear messages

**After `/compact`**: Read `CLAUDE.md` first to recover the core vision.

### Implementation Flow

```
┌─────────────────────────────────────────────────────────────┐
│  ORCHESTRATOR (Claude)                                      │
│  1. Review CLAUDE.md (especially CORE VISION)               │
│  2. Pick next component from implementation plan            │
│  3. Delegate to subagent with clear requirements            │
│  4. Subagent returns when tests pass                        │
│  5. Review, request changes if needed                       │
│  6. Commit working code                                     │
│  7. Repeat                                                  │
└─────────────────────────────────────────────────────────────┘
         │
         ▼
┌─────────────────────────────────────────────────────────────┐
│  SUBAGENT (delegated task)                                  │
│  1. Understand requirements                                 │
│  2. Write test file(s) first                                │
│  3. Write implementation                                    │
│  4. Run tests locally (bash, not on target VM)              │
│  5. Fix until tests pass                                    │
│  6. Return completed work to orchestrator                   │
└─────────────────────────────────────────────────────────────┘
```

### Testing Strategy

**Platform tests** (in `tests/`) verify the setup scripts and tools work correctly. These are written as bash scripts that can run on the target VM.

**Subagent local tests** verify script logic where possible without needing the full VM environment (e.g., parsing, output format, error handling).

**Integration tests** run on the separate test VM to verify end-to-end behavior.

## Conventions

### Script Style
- Use `set -euo pipefail` in all bash scripts
- Include usage/help text for all tools
- Log to audit trail where appropriate
- Use absolute paths where possible

### Documentation
- Each script should have a header comment explaining its purpose
- General docs go in `docs/`
- Implementation notes stay in code comments

### Git
- Commit working increments
- Clear commit messages describing what and why
- Tag releases with semantic versioning

## Testing Checklist

Before considering a component complete, verify on test VM:

- [ ] Script runs without errors
- [ ] Idempotent (can run multiple times safely)
- [ ] Permissions are correct
- [ ] Works for intended user (root/cct/agent)
- [ ] Integrates with dependent components
- [ ] Documented

## Coordinated Snapshots (Admin Tool)

The snapshot system allows admins to capture and restore the agent's complete state across both workspace and SDK repos. This enables:

- **Experiments from any starting point**: Reset to initial state, run agent, capture results
- **Branch management**: Create named snapshots, restore any previous state
- **Coordinated state**: Both workspace and SDK are branched/restored together

### Repository Structure

```
/opt/claude-code-thyself/repos/
├── origin.git      # bare repo - agent workspace
└── sdk-origin.git  # bare repo - SDK
```

### Agent Repo Remotes

```
/home/agent/dev/                    # workspace
├── origin → /opt/claude-code-thyself/repos/origin.git

/home/agent/dev/sdk/                # @anthropic-ai/sdk (from npm)
├── origin → /opt/claude-code-thyself/repos/sdk-origin.git
├── (no upstream - SDK source comes from npm, not GitHub)
```

### Snapshot Commands (Admin Only)

Run from the admin user's clone directory:

```bash
cd ~/claude-code-thyself

# Create a named snapshot (branches both repos, pushes to bare repos)
./scripts/admin/snapshot.sh create <name>

# List available coordinated snapshots
./scripts/admin/snapshot.sh list

# Restore a snapshot (fetches and checks out in both agent directories)
./scripts/admin/snapshot.sh restore <name>

# Reset to initial state (hard reset both repos to origin/main)
./scripts/admin/snapshot.sh reset

# Options
./scripts/admin/snapshot.sh <command> --force   # Skip confirmation prompts
./scripts/admin/snapshot.sh --help              # Show help
```

### Branch Naming Convention

All snapshot branches use prefix `reflex-snapshot-*` to avoid conflicts with upstream:

- `reflex-snapshot-initial` - the starting point
- `reflex-snapshot-experiment-001`
- `reflex-snapshot-before-sdk-refactor`

### Complete Experiment Workflow

```bash
# 1. Pull latest platform code and deploy
cd ~/claude-code-thyself
git pull
./scripts/admin/deploy.sh

# 2. Create initial snapshot (baseline)
./scripts/admin/snapshot.sh create initial

# 3. Start agent (first run uses initializer mode)
# Terminal 1: View output
tail -f /var/log/claude-code-thyself/agent-stdout.log

# Terminal 2: Interactive control
cct start
> agent-start --mode initializer

# 4. Monitor progress via the log output
# Send messages by typing at the cct> prompt

# 5. Stop agent when done with experiment
> agent-stop
> q

# 6. Capture results
./scripts/admin/snapshot.sh create after-first-run

# 7. Reset and try different approach
./scripts/admin/snapshot.sh reset
cct start
> agent-start               # Normal mode for subsequent runs

# 8. Compare results, restore best version
./scripts/admin/snapshot.sh restore after-first-run
```

---

## Sharing Improvements Across Instances

CCT is designed as an open-source project where many developers can run their own instances. Each agent makes improvements to its own codebase, and some of those improvements are valuable to share.

### Sharing Model

```
                 ┌─────────────────┐
                 │  Main CCT Repo  │
                 │   (upstream)    │
                 └────────┬────────┘
                          │ fork
        ┌─────────────────┼─────────────────┐
        ▼                 ▼                 ▼
   ┌─────────────┐  ┌─────────────┐  ┌─────────────┐
   │ Developer A │  │ Developer B │  │ Developer C │
   │    Fork     │  │    Fork     │  │    Fork     │
   └─────────────┘  └─────────────┘  └─────────────┘
         │                │                │
         ▼                ▼                ▼
   Agent Instance   Agent Instance   Agent Instance
```

- **GitHub forks** provide natural discovery (fork network, "Insights > Forks")
- **PRs to upstream** for improvements that benefit everyone
- **Fork-to-fork collaboration** as the community sees fit
- **Agents can already adopt improvements** using existing tools (Read, Bash, git)

### Current Capability

The agent can already review and adopt improvements from other instances:

```bash
# Fetch a PR diff from another fork
curl https://github.com/other-user/cct/pull/123.diff > /tmp/improvement.diff

# Review it
cat /tmp/improvement.diff

# Apply it
git apply /tmp/improvement.diff

# Or cherry-pick specific commits from another fork
git remote add other-fork https://github.com/other-user/cct.git
git fetch other-fork
git cherry-pick <commit-hash>
```

### Future: Diff Sharing Commands (TODO)

We plan to add slash commands/skills to streamline improvement sharing:

#### `/create-diff` - Package an improvement for sharing
Creates a diff with LLM-friendly metadata:
- Concise summary of what changed
- Overview of the improvement
- Instructions for applying
- Benefits and use cases
- Any caveats or requirements

Output format designed for easy ingestion by other agent instances.

#### `/review-diff <url>` - Evaluate an external improvement
Takes a URL to a diff/PR and lets the agent:
- Ingest and understand the changes
- Evaluate relevance to current goals
- Decide what (if anything) to adopt
- Provide reasoning for the decision

The agent chooses whether to apply, partially apply, or skip.

#### `/apply-diff <url>` - Apply an external improvement
Instructs the agent to apply a diff:
- Fetches the diff from the URL
- Applies it to the codebase
- Runs tests to verify
- Commits with appropriate attribution

Unlike `review-diff`, this insists the agent apply the changes (assuming tests pass).

---

## References

### Local Documentation
- [docs/sdk-reference.md](./docs/sdk-reference.md) - SDK capabilities reference for the agent (what's available to implement, catch-up vs novel opportunities)

### External Documentation
- [Anthropic Agent SDK Overview](https://platform.claude.com/docs/en/agent-sdk/overview) - SDK documentation
- [Agent SDK Plugins](https://platform.claude.com/docs/en/agent-sdk/plugins) - Plugin system documentation
- [@anthropic-ai/sdk on npm](https://www.npmjs.com/package/@anthropic-ai/sdk) - Base Anthropic SDK (source for agent modifications)
- [claude-mem](https://github.com/thedotmack/claude-mem) - Memory plugin
- [claude-mem Documentation](https://docs.claude-mem.ai/) - Full claude-mem docs

**Note:** The CCT agent cannot access external URLs (web access is disabled). The sdk-reference.md contains extracted information from the Anthropic SDK documentation.
