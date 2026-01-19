# Claude, Code Thyself

A sandboxed, self-improving AI agent platform.

'Claude, Code Thyself' (CCT) provides a secure environment where an AI agent can safely modify and improve its own codebase - including its runtime code and the Anthropic SDK itself - while operating within strict security boundaries enforced by Unix permissions, network restrictions, and an external CCT process.

Checkout the [launch post on substack](https://latentgeometrylab.robman.fyi/p/claude-code-thyself)

> 
> **WARNING:**
> 
> This project involves running a very autonomous agent. If you’re not comfortable with managing such a tool then you should think carefully before you experiment with this. These agents can run independently for extended periods and use a significant number of tokens - and therefore API costs.
> 
> This risk is your responsibility.
> 

## Background: What is Claude Code?

Claude Code is Anthropic's official CLI tool that allows developers to interact with Claude for software engineering tasks. When you run Claude Code, you're interacting with an AI agent that can read files, write code, execute commands, search codebases, and spawn sub-agents to handle complex tasks. The agent runs in a loop: it receives your prompt, thinks about what to do, uses tools to accomplish tasks, and responds.

However, Claude Code is a closed system. The code that implements the agent loop, tool execution, streaming, and all the infrastructure that makes Claude Code work is fully minified and not accessible to the user or to Claude itself. Claude Code can write application code, but it cannot inspect or modify the code that runs it.

## What is Claude, Code Thyself?

Claude, Code Thyself (CCT) is an experimental platform that inverts this relationship. It's a self-improving AI agent that can modify all of its own code, including the runtime infrastructure that executes it.

CCT does not use Claude Code or the claude-agent-sdk. Instead, it runs on a custom TypeScript implementation called `agent-runner.ts`, built directly on top of `@anthropic-ai/sdk` (Anthropic's base API library). This means every layer of the stack is visible, modifiable TypeScript:

```
+-------------------------------------+
|  agent-runner.ts (agent can modify) |  <-- Agent loop, tools, everything
+-------------------------------------|
|  @anthropic-ai/sdk (can modify)     |  <-- API client, streaming, messages
+-------------------------------------+
|  Claude API (api.anthropic.com)     |  <-- The LLM itself
+-------------------------------------+
```

The agent can read and modify `agent-runner.ts` to change how tools work, how the message loop behaves, how streaming is handled, and more. It can even modify the Anthropic SDK itself to change low-level API communication. When the agent commits changes and restarts, it runs on its new, improved codebase.

## The Two-Layer Safety Architecture

To prevent the agent from permanently breaking itself, CCT uses a two-layer architecture:

**Trusted Layer** (immutable to the agent): Owned by a separate system user (`cct`), this layer contains the CCT daemon that monitors agent health, handles automatic rollback if the agent crashes repeatedly, and provides core tools like heartbeat monitoring and safe git operations. The agent cannot modify this layer.

**Agent Layer** (fully mutable): The agent's workspace where all the code lives. The agent has complete control here and can modify anything, including its own runtime.

If the agent introduces a bug that causes crashes, the CCT daemon detects this (via heartbeat timeouts or repeated quick failures) and automatically rolls back to the last known working commit. Failed commits are preserved as git tags for forensic analysis, allowing the agent to investigate what went wrong and try again with fixes.

## Architectural Philosophy: Implement Patterns, Not Dependencies

The goal of CCT is NOT to recreate Claude Code. It's to enable the same types of behaviour and then experiment beyond that.

There are four relevant pieces in the Anthropic ecosystem:

| Component | Description | Source Available? |
|-----------|-------------|-------------------|
| Claude (LLM) | The model itself, accessed via API | N/A |
| @anthropic-ai/sdk | Base TypeScript library for API access | Yes (npm) |
| claude-agent-sdk | Higher-level agent framework | Largely minified |
| claude-code | The CLI product | Fully minified |

CCT's approach is to understand what claude-code and claude-agent-sdk provide (agent loops, tool execution, hooks, subagents, memory), implement those patterns directly using only `@anthropic-ai/sdk`, and then let the agent extend those implementations over time. This gives full source control, enables true self-improvement, and allows experimentation beyond what Claude Code does.

**Key architectural point**: CCT does NOT use claude-code or claude-agent-sdk. Instead, it uses a custom `agent-runner.ts` built directly on `@anthropic-ai/sdk` (the base Anthropic API library). This gives full source control and enables true self-improvement - the agent can modify ALL of its runtime code.

```
+---------------------------------------------------------------------+
|                       UBUNTU VM                                      |
+---------------------------------------------------------------------+
|                                                                      |
|  +---------------------------------------------------------------+  |
|  |  TRUSTED LAYER (cct user - immutable to agent)                |  |
|  |                                                                |  |
|  |  +-------------+  +-------------+  +-----------+  +--------+  |  |
|  |  | CCT         |  | TOOLS API   |  | CLAUDE-   |  | LOCAL  |  |  |
|  |  | DAEMON      |  | LAYER       |  | MEM       |  | ORIGIN |  |  |
|  |  |             |  |             |  | WORKER    |  | REPO   |  |  |
|  |  | - heartbeat |  | - features  |  |           |  |        |  |  |
|  |  | - rollback  |  | - progress  |  | localhost |  | (bare) |  |  |
|  |  | - spawn     |  | - git-safe  |  | :37777    |  |        |  |  |
|  |  | - alerts    |  | - benchmark |  |           |  |        |  |  |
|  |  +-------------+  +-------------+  +-----------+  +--------+  |  |
|  +---------------------------------------------------------------+  |
|                              |                                       |
|                              | executes tools, pushes/pulls          |
|                              v                                       |
|  +---------------------------------------------------------------+  |
|  |  AGENT LAYER (agent user - fully mutable workspace)           |  |
|  |                                                                |  |
|  |  +-----------------------------------------------------------+|  |
|  |  | WORKING REPO (/home/agent/dev)                            ||  |
|  |  |                                                            ||  |
|  |  | - Agent's own source code                                  ||  |
|  |  | - Tests and benchmarks                                     ||  |
|  |  | - @anthropic-ai/sdk in sdk/ (agent can modify!)           ||  |
|  |  +-----------------------------------------------------------+|  |
|  |                                                                |  |
|  |  +-----------------------------------------------------------+|  |
|  |  | agent-runner.ts (custom agent loop on @anthropic-ai/sdk)  ||  |
|  |  +-----------------------------------------------------------+|  |
|  +---------------------------------------------------------------+  |
|                                                                      |
+---------------------------------------------------------------------+
```

## Key Features

- **Sandboxed Execution**: Agent operates in a restricted environment with Unix permissions and network isolation
- **Auto-Recovery**: CCT daemon handles failures gracefully with automatic rollback
- **Persistent Memory**: Context survives across sessions via claude-mem plugin integration
- **Version-Controlled Progress**: Git tracks all changes with safe commit workflows
- **Safe Self-Modification**: Agent can improve itself within security bounds
- **Auditable Operations**: All tool usage is logged to an audit trail

---

## Table of Contents

1. [Prerequisites](#prerequisites)
2. [Quick Start](#quick-start)
3. [Configuration](#configuration)
4. [Setup Steps](#setup-steps)
5. [Repository Sync](#repository-sync)
6. [Platform Deployment](#platform-deployment)
7. [CCT CLI](#cct-cli)
8. [Snapshots](#snapshots-experiment-management)
9. [Tools](#tools)
10. [Testing](#testing)
11. [Project Structure](#project-structure)
12. [What's Next](#whats-next)

---

## Prerequisites

- **Operating System**: Ubuntu 22.04 or later
- **User Account**: A user with sudo privileges (e.g., `ubuntu`)
- **Git**: Installed and configured
- **SSH Access**: To upstream repository (for sync operations)
- **Anthropic API Key**: Required for agent operation

Verify your environment:

```bash
# Check Ubuntu version
lsb_release -a

# Verify sudo access
sudo -v

# Check git is installed
git --version
```

---

## Quick Start

### 1. Clone the Repository

```bash
git clone https://github.com/robman/claude-code-thyself.git
cd claude-code-thyself
```

### 2. Create Configuration File

```bash
# Copy template
sudo cp config/claude-code-thyself.conf.template /etc/claude-code-thyself.conf

# Edit with your values
sudo nano /etc/claude-code-thyself.conf
```

At minimum, set these required values:

```bash
CLAUDE_CODE_THYSELF_ADMIN_USER="ubuntu"
ANTHROPIC_API_KEY="sk-ant-..."
CLAUDE_CODE_THYSELF_REPO_SOURCE="git@github.com:your-org/your-agent-code-fork.git"
```

### 3. Run Setup

```bash
# Run all setup scripts
./scripts/setup/setup-all.sh [--skip-repo]
```

NOTE: Make sure you log out then back in again to the admin user account so the groups changes take effect.

### 4. Sync from Upstream

```bash
# Update agent's working copy
./scripts/admin/agent-sync.sh master
```

### 5. Deploy Platform Code

```bash
# Deploy tools, CCT scripts, and prompts to /opt/claude-code-thyself/
./scripts/admin/deploy.sh
```

### 6. Verify Installation

```bash
# Check system status
cct status

# Run health check
sudo -u cct /opt/claude-code-thyself/cct/health-check.sh
```

### 7. Start the Agent

```bash
# Terminal 1: View full agent output
tail -F /var/log/claude-code-thyself/agent-stdout.log

# or just the conversations
tail -F /var/log/claude-code-thyself/transcript.log

# Terminal 2: Interactive control
cct start

# First run - use initializer mode
cct> agent-start --mode initializer

# Subsequent runs - normal mode
cct> agent-start

# Type anything to interact with the agent
cct> Type your message and hit return

# Stop the agent
cct> agent-stop

# Quit
cct> q
```

---

## Configuration

Configuration is stored in `/etc/claude-code-thyself.conf`. Copy the template from `config/claude-code-thyself.conf.template`.

### Configuration Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `CLAUDE_CODE_THYSELF_ADMIN_USER` | `ubuntu` | User with sudo privileges who runs setup scripts |
| `CLAUDE_CODE_THYSELF_HOME` | `/opt/claude-code-thyself` | Installation directory for platform code, tools, and CCT |
| `CLAUDE_CODE_THYSELF_AGENT_HOME` | `/home/agent` | Agent user's home directory |
| `CLAUDE_CODE_THYSELF_LOG_DIR` | `/var/log/claude-code-thyself` | Directory for log files |
| `CLAUDE_MEM_PORT` | `37777` | Port for claude-mem memory service |
| `ANTHROPIC_API_KEY` | (required) | Anthropic API key for the agent |
| `CLAUDE_CODE_THYSELF_REPO_SOURCE` | (required) | Git URL for agent's source code repository |

### Example Configuration

```bash
# /etc/claude-code-thyself.conf

# Admin user (must have sudo privileges)
CLAUDE_CODE_THYSELF_ADMIN_USER="ubuntu"

# Installation paths
CLAUDE_CODE_THYSELF_HOME="/opt/claude-code-thyself"
CLAUDE_CODE_THYSELF_AGENT_HOME="/home/agent"
CLAUDE_CODE_THYSELF_LOG_DIR="/var/log/claude-code-thyself"

# claude-mem configuration
CLAUDE_MEM_PORT="37777"

# API credentials
ANTHROPIC_API_KEY="sk-ant-your-key-here"

# Source repository for your fork of the agent project 
CLAUDE_CODE_THYSELF_REPO_SOURCE="git@github.com:your-org/your-agent-code-fork.git"
```

---

## Setup Steps

The setup process is divided into modular scripts that can be run individually or via the master script.

### Master Setup Script

```bash
./scripts/setup/setup-all.sh [--skip-repo]
```

Options:
- `--skip-repo`: Skip repository cloning (use sync.sh instead for initial setup)

### Individual Setup Scripts

#### 00-prereqs.sh - Install System Dependencies

Installs required system packages:
- git, curl, jq
- sqlite3
- python3, python3-pip, python3-venv
- nodejs, npm
- iptables, quota, quotatool

```bash
./scripts/setup/00-prereqs.sh
```

#### 01-users.sh - Create System Users

Creates two system users:

| User | Purpose | Home Directory |
|------|---------|----------------|
| `cct` | Owns trusted infrastructure, manages agent lifecycle | `/opt/claude-code-thyself` |
| `agent` | Runs Claude SDK instance, restricted permissions | `/home/agent` |

Also adds the admin user and cct to the `agent` group for shared access to certain directories.

```bash
./scripts/setup/01-users.sh
```

#### 02-directories.sh - Create Directory Structure

Creates the full directory structure with proper ownership and permissions:

```
/opt/claude-code-thyself/     cct:cct            755
    cct/                      cct:cct            750
    tools/                    cct:cct            755
    repos/                    cct:agent          770
    state/                    cct:agent          770
    memory-layer/             cct:agent          750
        data/                 cct:agent          770
        config/               cct:agent          750
    config/                   cct:cct            755
        prompts/              cct:cct            755
    logs/                     cct:cct            755

/home/agent/                  agent:agent        750
    dev/                      agent:agent        755

/var/log/claude-code-thyself/ cct:cct            755
    sessions/                 cct:cct            755
```

```bash
./scripts/setup/02-directories.sh
```

#### 03-clone-repo.sh - Clone Source Repository (Optional)

Clones `CLAUDE_CODE_THYSELF_REPO_SOURCE` as a bare repository to serve as the local origin. This script is optional when using `sync.sh --setup` which is the preferred method.

```bash
./scripts/setup/03-clone-repo.sh [--force]
```

#### 06-agent-sdk.sh - Install Anthropic SDK and claude-mem

Installs `@anthropic-ai/sdk` (the base Anthropic API library) and claude-mem memory plugin:

- **@anthropic-ai/sdk**: Downloaded from npm to `/home/agent/dev/sdk/`
  - Local git tracking for agent modifications
  - Agent can modify SDK source and commit changes
  - Updates from npm can be merged with agent's local changes
- **claude-mem plugin**: Cloned to `~/.claude/plugins/claude-mem`
- **Bun runtime**: Auto-installed (required by claude-mem)
- **Worker scripts**: Start/stop/status scripts for the memory service

```bash
./scripts/setup/06-agent-sdk.sh
```

**Safeguards**: If the SDK has local modifications, the script preserves them and warns:
```
==========================================
SDK HAS LOCAL MODIFICATIONS - SKIPPING UPDATE
==========================================
  - 3 local commit(s) not in origin

To update manually:
  cd /home/agent/dev/sdk
  # download new version, merge with local changes
==========================================
```

After installation, start the claude-mem worker:

```bash
sudo -u agent /home/agent/.claude-mem/start-worker.sh
```

---

## Repository Sync

'Claude, Code Thyself' uses a three-repository model for safe code management:

```
+------------------+       +------------------+       +------------------+
|    UPSTREAM      |       |    ORIGIN.GIT    |       |   AGENT DEV      |
|   (GitHub/etc)   | ----> |   (bare repo)    | <---> |  (/home/agent/   |
|                  | fetch |  /opt/claude-    | push/ |     dev)         |
|                  |       |  code-thyself/   | pull  |                  |
+------------------+       +------------------+       +------------------+
       ^                          ^                          ^
       |                          |                          |
  Admin pushes              Local origin              Agent works
  updates here           for agent access              here
```

### Repositories Explained

1. **Upstream Remote** (e.g., GitHub): The authoritative source for the agent's code. Admins push updates here.

2. **origin.git** (`/opt/claude-code-thyself/repos/origin.git`): A bare repository that serves as the local "origin" for the agent. The agent pushes to and pulls from this repo. It syncs from upstream.

3. **Agent Working Copy** (`/home/agent/dev`): The agent's working directory where code is modified and tested.

### sync.sh - Sync origin.git from Upstream

The `sync.sh` script manages the origin.git repository.

#### Initial Setup

```bash
# Create origin.git by cloning from your fork of the project upstream
./scripts/admin/sync.sh --setup git@github.com:your-org/your-agent-code-fork.git
```

This command:
1. Clones the upstream repository as a bare repo to `origin.git`
2. Configures the "upstream" remote
3. Sets correct ownership (cct:agent) and permissions (770)

#### Pull Updates from Upstream

```bash
# Sync all branches from upstream
./scripts/admin/sync.sh

# Sync specific branch only
./scripts/admin/sync.sh --branch master 
```

#### Check Status

```bash
./scripts/admin/sync.sh --status
```

### agent-sync.sh - Update Agent's Working Copy

The `agent-sync.sh` script pulls updates into the agent's working directory. It supports both the workspace and SDK repositories.

```bash
# Sync workspace (default)
./scripts/admin/agent-sync.sh              # Pull current branch
./scripts/admin/agent-sync.sh master       # Checkout and pull master 

# Sync SDK
./scripts/admin/agent-sync.sh --sdk        # Pull SDK from local origin
./scripts/admin/agent-sync.sh --sdk master # Pull SDK master branch

# Sync both workspace and SDK
./scripts/admin/agent-sync.sh --all

# Update SDK from Anthropic GitHub upstream
./scripts/admin/agent-sync.sh --sdk-upstream
```

### Deploy vs Sync: What's the Difference?

| Script | What It Does | When to Use |
|--------|--------------|-------------|
| `deploy.sh` | Copies **platform code** (tools, CCT, prompts) from admin clone to `/opt/claude-code-thyself/` | After pulling platform updates, or modifying tools/CCT scripts |
| `sync.sh` | Updates `origin.git` bare repo from upstream | After changes are pushed to the upstream agent code repository |
| `agent-sync.sh` | Updates agent's working copy from `origin.git` | After `sync.sh`, or to switch agent branches |

**Platform code** = Tools, CCT scripts, prompts (the infrastructure)
**Agent code** = The agent's own application code that it modifies

### Typical Sync Workflow

```bash
# 1. Admin pushes updates to upstream (GitHub - NOTE: You are unlikely to have push privileges here)
git push origin master 

# 2. On the CCT VM, sync origin.git
./scripts/admin/sync.sh

# 3. Update agent's working copy
./scripts/admin/agent-sync.sh master 

# 4. If SDK upstream has updates you want
./scripts/admin/agent-sync.sh --sdk-upstream
```

---

## Platform Deployment

The platform code (tools, CCT scripts, prompts) must be deployed from the admin's working clone to `/opt/claude-code-thyself/` before CCT and the agent can use them.

### deploy.sh - Deploy Platform Code

The `deploy.sh` script copies platform code to the installed location with correct ownership and permissions.

```bash
# See what would be deployed (dry run)
./scripts/admin/deploy.sh --dry-run

# Deploy platform code
./scripts/admin/deploy.sh

# Force overwrite without prompting
./scripts/admin/deploy.sh --force
```

This deploys:

| Source | Destination | Ownership | Mode |
|--------|-------------|-----------|------|
| `tools/*` | `/opt/claude-code-thyself/tools/` | cct:cct | 755 |
| `cct/*` | `/opt/claude-code-thyself/cct/` | cct:cct | 750 |
| `config/prompts/*` | `/opt/claude-code-thyself/config/prompts/` | cct:cct | 644 |

### When to Deploy

Deploy after:
- Initial setup (after running setup scripts)
- Pulling platform updates (`git pull` in admin clone)
- Modifying tools or CCT scripts locally

### Running Deployed Scripts

After deployment, use the `cct` CLI (auto-sudos to cct user):

```bash
cct status             # Show system status
cct start              # Enter interactive mode
cct> agent-start       # Start the agent
cct> <message>         # Send message to agent
```

---

## CCT CLI

The `cct` command provides a unified interface for managing the monitor daemon and agent process. It automatically runs as the cct user.

### Interactive Mode

The primary way to use CCT is interactive mode:

```bash
cct start              # Enter interactive mode (auto-starts monitor)
```

This enters an interactive prompt (`cct>`) where you can control the agent and send messages directly.

**Interactive Commands:**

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

### Non-Interactive Commands

These commands can be run directly from the shell:

```bash
cct status             # Show agent, heartbeat, and session status
cct stop               # Stop monitor (prompts if agent running)
cct logs               # Show last 100 lines of CCT log
cct logs -f            # Follow/tail CCT log
cct agent-start        # Start agent (normal mode)
cct agent-start --mode initializer   # Start in initializer mode
cct agent-stop         # Stop agent
cct agent-restart      # Kill and restart agent
```

### Agent Modes

| Mode | Prompt Used | When to Use |
|------|-------------|-------------|
| `normal` | orchestrator.md | Standard operation, agent continues previous work |
| `initializer` | initializer.md | First run, fresh setup, agent explores environment |
| `recovery` | orchestrator.md + recovery context | After CCT rollback, agent investigates failure |

### Viewing Agent Output

The agent runs as a detached background process. View output by tailing logs:

```bash
# Agent stdout (all output)
tail -f /var/log/claude-code-thyself/agent-stdout.log

# Session-specific log
tail -f /var/log/claude-code-thyself/sessions/<session-id>.log

# CCT daemon log
tail -f /var/log/claude-code-thyself/cct.log
```

### Typical Workflow

```bash
# Terminal 1: View agent output
tail -f /var/log/claude-code-thyself/agent-stdout.log

# Terminal 2: Interactive control
cct start
cct> status                    # Check current status
cct> agent-start               # Start the agent
cct> Hello agent, please do X  # Send message to agent
cct> p                         # Pause (suspend heartbeat checks)
cct> r                         # Resume
cct> q                         # Quit (prompts about agent)
```

---

## Snapshots (Experiment Management)

The snapshot system allows admins to capture and restore coordinated state across both the agent workspace and SDK repos. This enables reproducible experiments.

### Why Snapshots?

- **Reproducible experiments**: Reset to a known state, run agent, capture results
- **Safe exploration**: Try different approaches without losing work
- **Coordinated state**: Both workspace and SDK are branched together

### Snapshot Commands

Run from the admin user's clone directory:

```bash
cd ~/claude-code-thyself

# Create a named snapshot
./scripts/admin/snapshot.sh create <name>

# List all coordinated snapshots
./scripts/admin/snapshot.sh list

# Restore a snapshot
./scripts/admin/snapshot.sh restore <name>

# Reset to initial state (master branch)
./scripts/admin/snapshot.sh reset

# Skip confirmation prompts
./scripts/admin/snapshot.sh reset --force
```

### Branch Naming

All snapshot branches use prefix `reflex-snapshot-*` to avoid conflicts:

- `reflex-snapshot-initial`
- `reflex-snapshot-experiment-001`
- `reflex-snapshot-before-sdk-change`

### Complete Experiment Workflow

```bash
# 1. Setup: Pull and deploy latest platform code
cd ~/claude-code-thyself
git pull
./scripts/admin/deploy.sh

# 2. Create baseline snapshot
./scripts/admin/snapshot.sh create initial

# 3. Run first experiment
# Terminal 1: tail -f /var/log/claude-code-thyself/agent-stdout.log
# Terminal 2:
cct start
cct> agent-start --mode initializer
# ... agent runs, makes changes ...
cct> agent-stop
cct> q
./scripts/admin/snapshot.sh create experiment-001

# 4. Reset and try different approach
./scripts/admin/snapshot.sh reset
# ... modify prompts or config ...
cct start
cct> agent-start
# ... agent runs differently ...
cct> agent-stop
cct> q
./scripts/admin/snapshot.sh create experiment-002

# 5. Compare and restore best result
./scripts/admin/snapshot.sh list
./scripts/admin/snapshot.sh restore experiment-001
```

---

## Tools

The agent has access to a set of executable tools located in `/opt/claude-code-thyself/tools/`. These tools are owned by cct and are execute-only for the agent.

| Tool | Description |
|------|-------------|
| `heartbeat` | Liveness signal - agent must call regularly to avoid CCT restart |
| `progress` | Session progress logging - append notes, read history, search entries |
| `features` | Feature/goal list management - track what the agent is working on |
| `git-safe` | Git wrapper with guardrails - prevents direct pushes to master, enforces commit messages |
| `benchmark` | Run benchmarks and track performance over time |

### heartbeat

Signals that the agent is alive. CCT monitors heartbeat age and will restart the agent if it becomes stale.

```bash
heartbeat update "ok" "working on feature X"
heartbeat read
heartbeat age    # Returns age in seconds
```

### progress

Maintains a session-persistent progress log.

```bash
progress append "Completed unit tests for auth module"
progress read 20           # Show last 20 entries
progress search "error"    # Search for entries containing "error"
```

### features

Manages the agent's goal/feature list.

```bash
features list              # List all features
features list pending      # List incomplete features
features add "auth" "core" "Implement authentication system"
features mark-pass "auth" /tmp/test-output.txt    # Requires evidence
features mark-fail "auth" "Tests failing on edge case"
features stats             # Show summary statistics
```

### git-safe

Git wrapper with safety guardrails.

```bash
git-safe status
git-safe log 20
git-safe diff
git-safe branch create feature/new-thing
git-safe add
git-safe commit "Implement new feature"    # Min 10 char message required
git-safe push dev                          # Cannot push directly to master 
git-safe merge dev master                  # Merge branches safely
```

### benchmark

Run benchmarks and track performance history.

```bash
benchmark run              # Run all benchmarks
benchmark run auth         # Run specific suite
benchmark compare          # Compare last two runs
benchmark history 10       # Show last 10 results
benchmark regression-check # Exit 1 if regressed from best
```

---

## Testing

Test suites are located in the `tests/` directory.

### Test Structure

```
tests/
    setup/
        test-setup-scripts.sh    # Test setup script functionality
    tools/
        test-heartbeat-progress.sh   # Test heartbeat and progress tools
        test-features-gitsafe.sh     # Test features and git-safe tools
        test-benchmark.sh            # Test benchmark tool
    dev/
        test-dev-tools.sh        # Development environment tests
```

### Running Tests

```bash
# Run all tests (from tests directory)
cd tests

# Run specific test suite
./setup/test-setup-scripts.sh
./tools/test-heartbeat-progress.sh
./tools/test-features-gitsafe.sh
./tools/test-benchmark.sh
```

### What Tests Verify

- **Setup Tests**: Verify that setup scripts are idempotent and create correct directory structure
- **Tool Tests**: Verify that each tool produces correct output and handles edge cases
- **Permission Tests**: Verify that agent cannot access protected areas
- **Integration Tests**: Verify end-to-end workflows

---

## Project Structure

```
claude-code-thyself/
|
|-- CLAUDE.md                    # Development guide for AI assistants
|-- README.md                    # This file
|
|-- config/
|   |-- claude-code-thyself.conf.template    # Configuration file template
|   `-- prompts/                 # Agent system prompts
|       |-- initializer.md       # First-run prompt
|       `-- orchestrator.md      # Main agent prompt
|
|-- scripts/
|   |-- setup/                   # One-time setup scripts
|   |   |-- lib/
|   |   |   `-- common.sh        # Shared functions
|   |   |-- 00-prereqs.sh        # Install system dependencies
|   |   |-- 01-users.sh          # Create cct and agent users
|   |   |-- 02-directories.sh    # Create directory structure
|   |   |-- 03-clone-repo.sh     # Clone source repository (optional)
|   |   |-- 06-agent-sdk.sh      # Install Agent SDK + claude-mem
|   |   `-- setup-all.sh         # Master setup script
|   |
|   `-- admin/                   # Ongoing admin scripts
|       |-- sync.sh              # Sync origin.git from upstream
|       |-- agent-sync.sh        # Update agent's working copy (workspace + SDK)
|       |-- deploy.sh            # Deploy platform code to /opt/claude-code-thyself
|       `-- snapshot.sh          # Coordinated snapshot management
|
|-- tools/                       # Agent-accessible tools
|   |-- lib/
|   |   `-- tool-common.sh       # Shared tool functions
|   |-- heartbeat                # Liveness signal
|   |-- progress                 # Progress log management
|   |-- features                 # Feature list CRUD
|   |-- git-safe                 # Git wrapper with guardrails
|   `-- benchmark                # Run benchmarks, track history
|
|-- agent-template/              # Initial agent workspace template
|   |-- agent-runner.ts          # TypeScript agent runner
|   |-- package.json             # Node.js dependencies
|   `-- tsconfig.json            # TypeScript configuration
|
|-- tests/                       # Test suites
|   |-- setup/
|   |   `-- test-setup-scripts.sh
|   |-- tools/
|   |   |-- test-heartbeat-progress.sh
|   |   |-- test-features-gitsafe.sh
|   |   `-- test-benchmark.sh
|   `-- dev/
|       `-- test-dev-tools.sh
|
|-- cct/                         # CCT daemon and CLI
|   |-- lib/
|   |   `-- cct-common.sh        # Shared CCT functions
|   |-- cct                      # Main CLI (cct start, cct status, etc.)
|   |-- monitor.sh               # Health check loop
|   |-- spawn-agent.sh           # Agent spawner (runs agent-runner.ts)
|   |-- rollback.sh              # Git rollback on failure
|   |-- health-check.sh          # System health validation
|   `-- alert.sh                 # Notification system
|
|-- systemd/                     # Optional systemd service files
|   |-- agent-cct.service
|   `-- claude-mem.service
|
`-- docs/                        # General documentation
    `-- sdk-reference.md         # SDK capabilities reference for the agent (what's available to implement, catch-up vs novel opportunities) 
```

---

## What's Next

'Claude, Code Thyself' is being developed in phases. Current status:

### Completed

- **Phase 1: Foundation**
  - Setup scripts (users, directories, permissions)
  - Configuration system
  - Repository sync scripts

- **Phase 2: Tools Layer**
  - heartbeat tool (with status modes: ok, working, waiting)
  - features tool
  - progress tool
  - git-safe tool (with test enforcement)
  - benchmark tool

- **Phase 3: CCT Daemon**
  - monitor.sh (main loop with heartbeat checking)
  - spawn-agent.sh (agent lifecycle management with TypeScript runner)
  - rollback.sh (git rollback with forensic tagging)
  - health-check.sh (system health validation)
  - alert.sh (notification system)
  - Commit stability tracking (auto-rollback after 3 failures)

- **Phase 4: Memory Layer (claude-mem)**
  - claude-mem plugin installation via 06-agent-sdk.sh
  - Worker management scripts (start/stop/status)
  - Full hook lifecycle integration in agent-runner.ts:
    - `initSession()` - session initialization (SessionStart hook)
    - `recordUserPrompt()` - user message tracking (UserPromptSubmit hook)
    - `storeObservation()` - tool execution capture (PostToolUse hook)
    - `storeSessionSummary()` - session end recording (Stop hook)
  - Failure tagging in CCT rollback.sh

- **Phase 5: Agent Runtime**
  - Custom `agent-runner.ts` built on `@anthropic-ai/sdk`
  - Tool execution (Bash, Read, Write, Edit, Glob, Grep)
  - Agent loop with streaming and turn management
  - Subagent support
  - Agent prompts (initializer, orchestrator)

- **Phase 6: Interactive Sessions & CLI**
  - Unified `cct` CLI with interactive mode (`cct>` prompt)
  - Agent runs as detached background process
  - Direct message sending via interactive prompt

- **Phase 7: Experiment Management**
  - Coordinated snapshots (workspace + SDK)
  - snapshot.sh admin tool (create/restore/list/reset)
  - SDK local origin with upstream remote

---

## License

See LICENSE file for details.

## Contributing

See CONTRIBUTING.md for development guidelines.

## Support

For issues and feature requests, please use the GitHub issue tracker.
