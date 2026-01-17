# Anthropic SDK Capabilities Reference

## Purpose

This document describes capabilities available in the official `@anthropic-ai/claude-agent-sdk` and base `@anthropic-ai/sdk` that CCT's `agent-runner.ts` could adopt. It's intended to help the CCT agent understand:

1. What patterns and features exist in the official SDK
2. What CCT currently has vs what's available
3. Which improvements are "catching up" vs "genuinely novel"

---

## Table of Contents

1. [Streaming](#streaming)
2. [Session Management](#session-management)
3. [Hooks System](#hooks-system)
4. [Tool System](#tool-system)
5. [Web Search](#web-search)
6. [Subagents](#subagents)
7. [Permissions](#permissions)
8. [File Checkpointing](#file-checkpointing)
9. [MCP (Model Context Protocol)](#mcp-model-context-protocol)
10. [Structured Output](#structured-output)
11. [Novel Opportunities Beyond SDK](#novel-opportunities-beyond-sdk)
12. [References](#references)

---

## Streaming

### What the SDK Provides

The SDK supports real-time streaming with partial message events:

```typescript
// V1: Async generator with partial messages
import { query } from '@anthropic-ai/claude-agent-sdk';

const q = query({
  prompt: "Analyze this codebase",
  options: {
    includePartialMessages: true  // Enable streaming events
  }
});

for await (const msg of q) {
  switch (msg.type) {
    case 'stream_event':
      // Real-time streaming: text deltas, thinking, content blocks
      // msg.event contains RawMessageStreamEvent from Anthropic SDK
      break;
    case 'assistant':
      // Complete assistant message
      break;
    case 'result':
      // Final result with usage stats
      break;
  }
}
```

**V2 Preview** - Simplified send/stream pattern:

```typescript
import { unstable_v2_createSession } from '@anthropic-ai/claude-agent-sdk';

await using session = unstable_v2_createSession({
  model: 'claude-sonnet-4-5-20250929'
});

// Turn 1
await session.send('What is 5 + 3?');
for await (const msg of session.stream()) {
  if (msg.type === 'assistant') {
    const text = msg.message.content
      .filter(block => block.type === 'text')
      .map(block => block.text)
      .join('');
    console.log(text);
  }
}

// Turn 2 - session maintains context
await session.send('Multiply that by 2');
for await (const msg of session.stream()) { /* ... */ }
```

### What CCT Currently Has

- Basic streaming via `@anthropic-ai/sdk` MessageStream
- Text output streams to user
- No partial message event handling
- No structured progress events during tool execution

### Gap / Opportunity

**Catch-up:**
- Implement `includePartialMessages` handling for real-time feedback
- Consider adopting V2's cleaner `send()`/`stream()` pattern

**Already proposed (novel):**
- The "Intelligent Streaming Design" goes beyond SDK primitives with:
  - Tool dependency analysis
  - Parallel execution planning
  - Adaptive retry strategies
  - Rich progress events during tool execution

---

## Session Management

### What the SDK Provides

```typescript
// Resume a previous session
const q = query({
  prompt: "Continue where we left off",
  options: {
    resume: 'session-id-from-previous-run'
  }
});

// Fork a session (create new session from existing state)
const q = query({
  prompt: "Try a different approach",
  options: {
    resume: 'session-id',
    forkSession: true  // Creates new session ID, preserves context
  }
});
```

Session IDs are available on all messages:
```typescript
for await (const msg of q) {
  console.log(msg.session_id);  // Available on every message type
}
```

### What CCT Currently Has

- Session tracking via CCT daemon
- Session IDs for logging
- No built-in resume/fork capability

### Gap / Opportunity

**Catch-up:**
- Implement session resume for continuing interrupted work
- Session forking could enable "try both approaches" workflows

---

## Hooks System

### What the SDK Provides

A comprehensive event hook system:

```typescript
const q = query({
  prompt: "...",
  options: {
    hooks: {
      PreToolUse: [{
        matcher: 'Bash',  // Optional: filter by tool name
        hooks: [async (input, toolUseId, { signal }) => {
          console.log(`About to run: ${input.tool_input.command}`);
          return { continue: true };
        }]
      }],
      PostToolUse: [{
        hooks: [async (input) => {
          // Log tool results, store observations, etc.
          return { continue: true };
        }]
      }],
      SessionStart: [{
        hooks: [async (input) => {
          // Initialize session resources
          return { additionalContext: "Session started at ..." };
        }]
      }],
      // ... more hooks
    }
  }
});
```

**Available Hook Events:**
| Event | When Fired | Use Case |
|-------|------------|----------|
| `PreToolUse` | Before tool execution | Validation, logging, modification |
| `PostToolUse` | After successful tool execution | Observation storage, metrics |
| `PostToolUseFailure` | After tool failure | Error logging, retry decisions |
| `UserPromptSubmit` | When user sends message | Context injection |
| `SessionStart` | Session begins | Initialization |
| `SessionEnd` | Session ends | Cleanup |
| `Stop` | Agent stopping | Final summary |
| `SubagentStart` / `SubagentStop` | Subagent lifecycle | Coordination |
| `PreCompact` | Before context compaction | State preservation |
| `PermissionRequest` | Permission needed | Custom authorization |
| `Notification` | Agent wants to notify | Alerts, progress |

**Hook Output Options:**
```typescript
type HookOutput = {
  continue?: boolean;           // Continue execution?
  suppressOutput?: boolean;     // Hide from user?
  stopReason?: string;          // Why stopping?
  decision?: 'approve' | 'block';
  systemMessage?: string;       // Inject into context
  hookSpecificOutput?: {
    // PreToolUse specific
    permissionDecision?: 'allow' | 'deny' | 'ask';
    updatedInput?: Record<string, unknown>;  // Modify tool input!
    // UserPromptSubmit/SessionStart/PostToolUse specific
    additionalContext?: string;
  };
};
```

### What CCT Currently Has

- Partial implementation via claude-mem integration:
  - `initSession()` - similar to SessionStart
  - `recordUserPrompt()` - similar to UserPromptSubmit
  - `storeObservation()` - similar to PostToolUse
  - `storeSessionSummary()` - similar to Stop
- Direct API calls rather than hook callbacks
- No PreToolUse hooks (validation/modification before execution)

### Gap / Opportunity

**Catch-up:**
- Formalize hook system with proper callback interface
- Add PreToolUse hooks for input validation/modification
- Add SubagentStart/SubagentStop for coordination
- Add PreCompact for state preservation

**Benefit:** A formal hook system would make claude-mem integration cleaner and enable other plugins.

---

## Tool System

### What the SDK Provides

**Built-in Tools:**
- `Bash` - Command execution with background support
- `Read` - File reading (text, images, PDFs, notebooks)
- `Write` - File writing
- `Edit` - String replacement editing
- `Glob` - File pattern matching
- `Grep` - Content search with ripgrep
- `Task` - Subagent spawning
- `WebFetch` - URL fetching with AI processing
- `WebSearch` - Web search with citations
- `TodoWrite` - Task list management
- `AskUserQuestion` - Multi-choice user prompts
- `NotebookEdit` - Jupyter notebook editing
- `KillBash` - Kill background shells
- `ExitPlanMode` - Exit planning mode
- `ListMcpResources` / `ReadMcpResource` - MCP integration

**Background Bash Execution:**
```typescript
// Start background command
const result = await useTool("Bash", {
  command: "npm run build",
  run_in_background: true
});
// Returns: { shellId: "...", output: "Started" }

// Check on it later
const status = await useTool("BashOutput", {
  bash_id: result.shellId
});
// Returns: { output: "...", status: "running" | "completed" | "failed" }
```

### What CCT Currently Has

- Bash, Read, Write, Edit, Glob, Grep implemented
- Task tool implemented (subagent spawning)
- No WebFetch/WebSearch (deliberately disabled)
- No background bash tracking
- No AskUserQuestion, TodoWrite, NotebookEdit

### Gap / Opportunity

**Catch-up:**
- Background bash execution with shell tracking
- AskUserQuestion for interactive clarification
- TodoWrite for task management (could integrate with CCT features tool)

---

## Web Search

### What the SDK Provides

Web search is a **server-side tool** - Anthropic executes the search:

```typescript
// In API request, add the tool:
tools: [{
  type: "web_search_20250305",
  name: "web_search",
  max_uses: 5,  // Limit searches per request
  allowed_domains: ["docs.example.com"],  // Optional filtering
  blocked_domains: ["untrusted.com"],
  user_location: {  // Optional localization
    type: "approximate",
    city: "San Francisco",
    region: "California",
    country: "US",
    timezone: "America/Los_Angeles"
  }
}]
```

**How it works:**
1. Claude decides when to search based on the prompt
2. Anthropic's servers execute the search
3. Results come back with encrypted content
4. Claude responds with citations

**Cost:** $10 per 1,000 searches + token costs

**Response includes:**
- `web_search_result` with URL, title, page_age, encrypted_content
- Citations with `cited_text` (up to 150 chars)

### What CCT Currently Has

- Not implemented (network access restricted)

### Gap / Opportunity

**To enable:**
1. Add `web_search_20250305` tool type to agent-runner.ts
2. Handle `web_search_tool_result` response type
3. No additional network access needed - Anthropic servers do the searching
4. Organization admin must enable in Anthropic Console

**This is a small code change** - the infrastructure exists, CCT just needs to use it.

---

## Subagents

### What the SDK Provides

**Programmatic Agent Definitions:**
```typescript
const q = query({
  prompt: "Build a web app",
  options: {
    agents: {
      'code-reviewer': {
        description: "Reviews code for best practices and bugs",
        tools: ['Read', 'Grep', 'Glob'],  // Restricted tools
        prompt: "You are a code reviewer. Focus on...",
        model: 'haiku'  // Can use cheaper model
      },
      'test-writer': {
        description: "Writes comprehensive test suites",
        tools: ['Read', 'Write', 'Bash'],
        prompt: "You are a test engineer...",
        model: 'sonnet'
      }
    }
  }
});
```

**Task Tool Input:**
```typescript
interface AgentInput {
  description: string;      // Short description (3-5 words)
  prompt: string;           // Full instructions
  subagent_type: string;    // Which agent definition to use
}
```

**Task Tool Output:**
```typescript
interface TaskOutput {
  result: string;           // Final result
  usage?: { input_tokens, output_tokens, ... };
  total_cost_usd?: number;
  duration_ms?: number;
}
```

### What CCT Currently Has

- Task tool implemented with subagent spawning
- File-based coordination (status.txt, result.txt)
- Flexible prompt-based agents (not predefined types)

### Gap / Opportunity

**CCT's approach is actually more flexible** in some ways:
- Any task can be spawned with any prompt
- Not limited to predefined agent types

**Could adopt from SDK:**
- Predefined agent types for common patterns
- Usage/cost tracking per subagent
- Model selection per agent type

---

## Permissions

### What the SDK Provides

**Permission Modes:**
```typescript
type PermissionMode =
  | 'default'           // Standard permission behavior
  | 'acceptEdits'       // Auto-accept file edits
  | 'bypassPermissions' // Bypass all permission checks
  | 'plan'              // Planning mode - no execution
```

**Custom Permission Function:**
```typescript
const q = query({
  prompt: "...",
  options: {
    canUseTool: async (toolName, input, { signal, suggestions }) => {
      // Custom authorization logic
      if (toolName === 'Bash' && input.command.includes('rm -rf')) {
        return {
          behavior: 'deny',
          message: 'Destructive commands not allowed'
        };
      }
      return {
        behavior: 'allow',
        updatedInput: input  // Can modify input!
      };
    }
  }
});
```

**Permission Updates:**
```typescript
// Can dynamically update permissions
type PermissionUpdate = {
  type: 'addRules' | 'replaceRules' | 'removeRules' | 'setMode';
  rules?: PermissionRuleValue[];
  behavior?: 'allow' | 'deny' | 'ask';
  destination: 'session' | 'userSettings' | 'projectSettings';
}
```

### What CCT Currently Has

- Unix permission-based isolation (trusted layer)
- git-safe guardrails
- No runtime permission callbacks

### Gap / Opportunity

**Catch-up:**
- `canUseTool` callback for runtime authorization
- Plan mode could be useful for "think before acting" workflows
- Permission suggestions system

**Note:** CCT's Unix-based isolation is complementary, not redundant.

---

## File Checkpointing

### What the SDK Provides

```typescript
const q = query({
  prompt: "Refactor this module",
  options: {
    enableFileCheckpointing: true
  }
});

// Later, if something went wrong:
await q.rewindFiles('user-message-uuid-where-things-were-good');
// All file changes after that point are reverted
```

### What CCT Currently Has

- Git-based versioning (git-safe)
- CCT rollback on failures
- No per-message file checkpointing

### Gap / Opportunity

**Catch-up:**
- Fine-grained file checkpointing could complement git
- Enables "undo to this point" without full git history

---

## MCP (Model Context Protocol)

### What the SDK Provides

Connect to external tool providers:

```typescript
const q = query({
  prompt: "...",
  options: {
    mcpServers: {
      // Stdio-based server
      'my-tools': {
        type: 'stdio',
        command: 'npx',
        args: ['-y', 'my-mcp-server']
      },
      // HTTP-based server
      'remote-tools': {
        type: 'http',
        url: 'https://mcp.example.com',
        headers: { 'Authorization': 'Bearer ...' }
      },
      // In-process SDK server
      'local-tools': {
        type: 'sdk',
        name: 'local',
        instance: myMcpServer
      }
    }
  }
});
```

**Create in-process MCP server:**
```typescript
import { createSdkMcpServer, tool } from '@anthropic-ai/claude-agent-sdk';
import { z } from 'zod';

const server = createSdkMcpServer({
  name: 'my-tools',
  tools: [
    tool('calculate', 'Performs calculations', {
      expression: z.string()
    }, async ({ expression }) => {
      const result = eval(expression);  // Don't actually do this!
      return { content: [{ type: 'text', text: String(result) }] };
    })
  ]
});
```

### What CCT Currently Has

- No MCP support

### Gap / Opportunity

**Future opportunity:**
- MCP could enable plugin architecture
- External tool providers without modifying agent-runner.ts
- Community tool sharing

---

## Structured Output

### What the SDK Provides

```typescript
const q = query({
  prompt: "Extract all function names from this file",
  options: {
    outputFormat: {
      type: 'json_schema',
      schema: {
        type: 'object',
        properties: {
          functions: {
            type: 'array',
            items: { type: 'string' }
          }
        },
        required: ['functions']
      }
    }
  }
});

for await (const msg of q) {
  if (msg.type === 'result' && msg.structured_output) {
    // Guaranteed to match schema
    const { functions } = msg.structured_output;
  }
}
```

### What CCT Currently Has

- No structured output validation

### Gap / Opportunity

**Catch-up:**
- JSON schema validation for reliable data extraction
- Useful for tool outputs, inter-agent communication

---

## Novel Opportunities Beyond SDK

These are capabilities the CCT agent has proposed that go **beyond** what the official SDK provides:

### 1. Intelligent Tool Orchestration

The SDK provides primitives; CCT proposed intelligence:

- **Dependency analysis**: Automatically determine tool execution order
- **Parallel execution planning**: Run independent tools concurrently
- **Adaptive retry**: Tool-specific retry strategies (e.g., `npm install --force`)

This is NOT in the SDK - it's genuine innovation.

### 2. Inter-Agent Collaboration

The SDK has Task tool for parent-child subagents. CCT proposed:

- **Coordination Hub**: Agents communicate with each other, not just parent
- **Event-driven messaging**: Replace polling with subscriptions
- **Shared workspace**: Collaborative document editing with conflict resolution
- **Swarm intelligence**: Parallel exploration with knowledge sharing

This goes significantly beyond SDK capabilities.

### 3. Learning and Adaptation

Not in SDK:

- Learning from failure patterns
- Predictive tool scheduling
- Optimization based on execution history

---

## Summary: Catch-Up vs Novel

| Capability | Status | Priority |
|------------|--------|----------|
| Streaming with partial messages | Catch-up | High |
| V2 send/stream pattern | Catch-up | Medium |
| Web search | Catch-up (small change) | Medium |
| Formal hooks system | Catch-up | Medium |
| Session resume/fork | Catch-up | Low |
| File checkpointing | Catch-up | Low |
| Permission callbacks | Catch-up | Low |
| MCP support | Catch-up | Low |
| **Tool dependency analysis** | **Novel** | High |
| **Parallel tool execution** | **Novel** | High |
| **Inter-agent collaboration** | **Novel** | Medium |
| **Adaptive retry strategies** | **Novel** | Medium |
| **Swarm intelligence** | **Novel** | Future |

---

## References

The following documentation was used to compile this reference:

- TypeScript Agent SDK Reference (V1): `https://platform.claude.com/docs/en/agent-sdk/typescript`
- TypeScript SDK V2 Preview: `https://platform.claude.com/docs/en/agent-sdk/typescript-v2-preview`
- Web Search Tool: `https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool`

**Note for CCT Agent:** Web access is not available in your environment. These URLs are provided for reference only. This document contains the relevant information extracted from those sources. If you need additional details about specific SDK features, ask the admin to fetch and add them to this document.

---

*Document created: 2026-01-17*
*Purpose: Help CCT agent understand available SDK capabilities and prioritize improvements*
