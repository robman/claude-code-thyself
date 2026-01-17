#!/usr/bin/env npx ts-node
/**
 * agent-runner.ts - TypeScript Agent SDK runner for 'Claude, Code Thyself'
 *
 * This script runs the Claude Agent SDK with the specified prompt and configuration.
 * It is called by spawn-agent.sh as the agent user.
 *
 * Usage: npx ts-node agent-runner.ts <prompt-file> <session-id> [mode]
 *
 * Arguments:
 *   prompt-file  - Path to file containing the agent prompt
 *   session-id   - Unique session identifier for tracking
 *   mode         - Session mode: normal, initializer, recovery (default: normal)
 *
 * Environment Variables:
 *   ANTHROPIC_API_KEY      - Required: API key for Anthropic
 *   AGENT_SESSION_ID       - Session ID (also passed as arg)
 *   AGENT_WORKING_DIR      - Working directory for agent (default: ~/dev)
 *   CLAUDE_MEM_WORKER_PORT - Port for claude-mem worker (default: 37777)
 *
 * Exit Codes:
 *   0 - Session completed successfully
 *   1 - Error in setup or execution
 *   2 - Invalid arguments
 */

import { Anthropic } from "@anthropic-ai/sdk";
import * as fs from "fs";
import * as path from "path";

// ============================================================================
// Types
// ============================================================================

interface AgentMessage {
  role: "user" | "assistant";
  content: string | ContentBlock[];
}

interface ContentBlock {
  type: string;
  id?: string;
  text?: string;
  name?: string;
  input?: Record<string, unknown>;
  tool_use_id?: string;
  content?: string;
}

interface ToolUseBlock {
  type: "tool_use";
  id: string;
  name: string;
  input: Record<string, unknown>;
}

interface ToolResultBlock {
  type: "tool_result";
  tool_use_id: string;
  content: string;
  is_error?: boolean;
}

// ============================================================================
// Configuration
// ============================================================================

const ALLOWED_TOOLS = [
  "Read",
  "Write",
  "Edit",
  "Bash",
  "Glob",
  "Grep",
  "Task",
  // WebFetch and WebSearch disabled - agent should not access external web
];

// Maximum conversation turns before auto-exit
const MAX_TURNS = 500;

// Heartbeat interval in milliseconds
const HEARTBEAT_INTERVAL_MS = 60000;

// Pause state file path
const PAUSE_FILE = "/opt/claude-code-thyself/state/agent-paused";

// Pause check interval in milliseconds
const PAUSE_CHECK_INTERVAL_MS = 5000;

// Graceful shutdown request file path
const SHUTDOWN_FILE = "/opt/claude-code-thyself/state/shutdown-requested";

// Restart request file path (created by request-restart tool)
const RESTART_FILE = "/opt/claude-code-thyself/state/restart-requested";

// ============================================================================
// Argument Parsing
// ============================================================================

function parseArgs(): { promptFile: string; sessionId: string; mode: string } {
  const args = process.argv.slice(2);

  if (args.length < 2) {
    console.error("Usage: npx ts-node agent-runner.ts <prompt-file> <session-id> [mode]");
    console.error("");
    console.error("Arguments:");
    console.error("  prompt-file  - Path to file containing the agent prompt");
    console.error("  session-id   - Unique session identifier");
    console.error("  mode         - Session mode: normal, initializer, recovery");
    process.exit(2);
  }

  const [promptFile, sessionId, mode = "normal"] = args;

  // Validate prompt file exists
  if (!fs.existsSync(promptFile)) {
    console.error(`Error: Prompt file not found: ${promptFile}`);
    process.exit(2);
  }

  // Validate mode
  const validModes = ["normal", "initializer", "recovery"];
  if (!validModes.includes(mode)) {
    console.error(`Error: Invalid mode '${mode}'. Valid modes: ${validModes.join(", ")}`);
    process.exit(2);
  }

  return { promptFile, sessionId, mode };
}

// ============================================================================
// Environment Setup
// ============================================================================

function validateEnvironment(): void {
  if (!process.env.ANTHROPIC_API_KEY) {
    console.error("Error: ANTHROPIC_API_KEY environment variable is required");
    process.exit(1);
  }
}

function getWorkingDirectory(): string {
  return process.env.AGENT_WORKING_DIR || path.join(process.env.HOME || "/home/agent", "dev");
}

// ============================================================================
// Heartbeat Management
// ============================================================================

let heartbeatTimer: NodeJS.Timeout | null = null;

function sendHeartbeat(sessionId: string, status: string): void {
  // Use the heartbeat tool if available in PATH
  const heartbeatPath = "/opt/claude-code-thyself/tools/heartbeat";

  try {
    if (fs.existsSync(heartbeatPath)) {
      const { execSync } = require("child_process");
      execSync(`${heartbeatPath} update "${status}" "agent-runner"`, {
        env: {
          ...process.env,
          AGENT_SESSION_ID: sessionId,
        },
        stdio: "ignore",
      });
    }
  } catch (error) {
    // Heartbeat failure is non-fatal, just log it
    console.error(`[HEARTBEAT] Failed to send heartbeat: ${error}`);
  }
}

function startHeartbeat(sessionId: string): void {
  // Send initial heartbeat
  sendHeartbeat(sessionId, "running");

  // Set up periodic heartbeat
  heartbeatTimer = setInterval(() => {
    sendHeartbeat(sessionId, "running");
  }, HEARTBEAT_INTERVAL_MS);
}

function stopHeartbeat(): void {
  if (heartbeatTimer) {
    clearInterval(heartbeatTimer);
    heartbeatTimer = null;
  }
}

// ============================================================================
// Pause State Management
// ============================================================================

/**
 * Check if the agent is currently paused.
 */
function isAgentPaused(): boolean {
  return fs.existsSync(PAUSE_FILE);
}

/**
 * Wait while the agent is paused, checking every PAUSE_CHECK_INTERVAL_MS.
 * Logs when paused and when resumed.
 */
async function waitWhilePaused(): Promise<void> {
  if (!isAgentPaused()) {
    return;
  }

  log("INFO", "Agent is paused. Waiting for resume...");

  while (isAgentPaused()) {
    await new Promise((resolve) => setTimeout(resolve, PAUSE_CHECK_INTERVAL_MS));
  }

  log("INFO", "Agent resumed. Continuing operation.");
}

// ============================================================================
// Subagent Spawning
// ============================================================================

/**
 * Spawn a subagent with the given task description and prompt.
 * Creates a temporary prompt file and spawns the agent in background.
 */
function spawnSubagent(description: string, prompt: string): string {
  const { spawn } = require("child_process");
  const workingDir = getWorkingDirectory();

  try {
    // Generate unique subagent ID
    const timestamp = new Date().toISOString().replace(/[:.]/g, "-");
    const subagentId = `subagent-${timestamp}-${Math.random().toString(36).substr(2, 9)}`;

    // Create subagent directory for coordination
    const subagentDir = path.join(workingDir, "subagents", subagentId);
    if (!fs.existsSync(subagentDir)) {
      fs.mkdirSync(subagentDir, { recursive: true });
    }

    // Create prompt file
    const promptFile = path.join(subagentDir, "prompt.md");
    const fullPrompt = `# Subagent Task: ${description}

${prompt}

## Coordination Instructions

You are a subagent spawned to complete a specific task.

1. Your working directory is: ${workingDir}
2. Your output directory is: ${subagentDir}
3. Create a 'status.txt' file to report your status
4. Create a 'result.txt' file with your final output
5. Create a 'done.txt' file when completely finished

Work independently but leave clear status and results for the parent agent.`;

    fs.writeFileSync(promptFile, fullPrompt, "utf-8");

    // Create initial status file
    const statusFile = path.join(subagentDir, "status.txt");
    fs.writeFileSync(statusFile, "spawning", "utf-8");

    // Log subagent creation
    log("INFO", `Spawning subagent: ${subagentId}`);
    log("INFO", `Subagent task: ${description.slice(0, 100)}...`);
    log("INFO", `Subagent directory: ${subagentDir}`);

    // Spawn subagent in background
    const nodeExecutable = process.execPath;
    const tsNodePath = path.join(workingDir, "node_modules", ".bin", "ts-node");
    const agentRunnerPath = path.join(workingDir, "agent-runner.ts");

    // Check if ts-node exists
    if (!fs.existsSync(tsNodePath)) {
      throw new Error("ts-node not found - cannot spawn subagent");
    }

    // Spawn the subagent process
    const subagentProcess = spawn(
      nodeExecutable,
      [tsNodePath, agentRunnerPath, promptFile, subagentId, "normal"],
      {
        detached: true,
        stdio: ["ignore", "ignore", "ignore"],
        cwd: workingDir,
        env: {
          ...process.env,
          AGENT_SESSION_ID: subagentId,
          AGENT_WORKING_DIR: workingDir,
          CLAUDE_MEM_WORKER_PORT: process.env.CLAUDE_MEM_WORKER_PORT || "37777",
        },
      }
    );

    // Detach the process so it runs independently
    subagentProcess.unref();

    // Update status
    fs.writeFileSync(statusFile, `running:${subagentProcess.pid}`, "utf-8");

    const result = `Subagent spawned successfully:
- ID: ${subagentId}
- PID: ${subagentProcess.pid}
- Task: ${description}
- Directory: ${subagentDir}
- Status: Check ${statusFile}
- Results: Will be in ${path.join(subagentDir, "result.txt")}

The subagent is running independently. Monitor its progress via the status.txt file.`;

    log("INFO", `Subagent ${subagentId} spawned with PID ${subagentProcess.pid}`);
    return result;
  } catch (error) {
    const errorMsg = `Failed to spawn subagent: ${error}`;
    log("ERROR", errorMsg);
    return errorMsg;
  }
}

// ============================================================================
// Graceful Shutdown Management
// ============================================================================

/**
 * Check if a graceful shutdown has been requested.
 */
function isShutdownRequested(): boolean {
  return fs.existsSync(SHUTDOWN_FILE);
}

/**
 * Handle graceful shutdown: commit any uncommitted changes and exit.
 * Returns true to signal the main loop to exit.
 */
function handleGracefulShutdown(): boolean {
  log("INFO", "Graceful shutdown requested");

  const workingDir = getWorkingDirectory();
  const { execSync } = require("child_process");

  try {
    // Check for uncommitted changes
    const status = execSync("git status --porcelain", {
      cwd: workingDir,
      encoding: "utf-8",
    });

    if (status.trim()) {
      log("INFO", "Uncommitted changes detected, creating auto-commit");
      try {
        execSync("git add -A && git commit -m \"Auto-commit before shutdown\"", {
          cwd: workingDir,
          encoding: "utf-8",
        });
        log("INFO", "Auto-commit successful");
      } catch (commitError) {
        log("WARN", `Auto-commit failed: ${commitError}`);
      }
    } else {
      log("INFO", "No uncommitted changes to commit");
    }
  } catch (error) {
    log("WARN", `Failed to check/commit changes: ${error}`);
  }

  return true;
}

// ============================================================================
// Restart Request Management
// ============================================================================

/**
 * Check if a restart has been requested (via request-restart tool).
 */
function isRestartRequested(): boolean {
  return fs.existsSync(RESTART_FILE);
}

/**
 * Get the restart reason from the restart request file.
 */
function getRestartReason(): string {
  try {
    const content = fs.readFileSync(RESTART_FILE, "utf-8");
    const data = JSON.parse(content);
    return data.reason || "Code update";
  } catch {
    return "Code update";
  }
}

/**
 * Handle restart request: clean up the request file and exit cleanly.
 * The cct's auto-respawn will start a new session.
 */
function handleRestartRequest(): void {
  const reason = getRestartReason();
  log("INFO", `Restart requested: ${reason}`);

  // Remove the restart request file
  try {
    fs.unlinkSync(RESTART_FILE);
    log("INFO", "Restart request file cleared");
  } catch (error) {
    log("WARN", `Failed to clear restart request file: ${error}`);
  }
}

// ============================================================================
// Logging
// ============================================================================

const LOG_DIR = process.env.CLAUDE_CODE_THYSELF_LOG_DIR || "/var/log/claude-code-thyself";

// Transcript log file handle (initialized in main)
let transcriptStream: fs.WriteStream | null = null;

// Current session info for transcript markers
let currentSessionId: string | null = null;
let currentSessionMode: string | null = null;

function log(level: string, message: string): void {
  const timestamp = new Date().toISOString();
  console.log(`[${timestamp}] [${level}] ${message}`);
}

/**
 * Format a timestamp for the transcript log.
 * Format: [YYYY-MM-DD HH:MM:SS]
 */
function formatTranscriptTimestamp(): string {
  const now = new Date();
  const year = now.getFullYear();
  const month = String(now.getMonth() + 1).padStart(2, "0");
  const day = String(now.getDate()).padStart(2, "0");
  const hours = String(now.getHours()).padStart(2, "0");
  const minutes = String(now.getMinutes()).padStart(2, "0");
  const seconds = String(now.getSeconds()).padStart(2, "0");
  return `[${year}-${month}-${day} ${hours}:${minutes}:${seconds}]`;
}

/**
 * Write a line to the transcript log.
 * The transcript contains only human-readable messages (assistant text and user input).
 */
function writeTranscript(role: "Assistant" | "User" | "System", message: string): void {
  if (!transcriptStream) return;

  const timestamp = formatTranscriptTimestamp();
  if (role === "System") {
    transcriptStream.write(`${timestamp} === ${message} ===\n`);
  } else {
    transcriptStream.write(`${timestamp} [${role}] ${message}\n`);
  }
}

/**
 * Write the session start separator to the transcript.
 * Format:
 * [timestamp] === Session: <session-id> ===
 * [timestamp] Mode: <mode>
 * [timestamp] Started: <ISO timestamp>
 * (blank line)
 */
function writeSessionStartSeparator(): void {
  if (!transcriptStream || !currentSessionId || !currentSessionMode) return;

  const timestamp = formatTranscriptTimestamp();
  const isoTimestamp = new Date().toISOString();

  transcriptStream.write(`${timestamp} === Session: ${currentSessionId} ===\n`);
  transcriptStream.write(`${timestamp} Mode: ${currentSessionMode}\n`);
  transcriptStream.write(`${timestamp} Started: ${isoTimestamp}\n`);
  transcriptStream.write(`\n`);
}

/**
 * Write the session end separator to the transcript.
 * Format:
 * [timestamp] === Session Ended: <session-id> ===
 */
function writeSessionEndSeparator(): void {
  if (!transcriptStream || !currentSessionId) return;

  const timestamp = formatTranscriptTimestamp();
  transcriptStream.write(`${timestamp} === Session Ended: ${currentSessionId} ===\n`);
}

/**
 * Initialize the transcript log file for the session.
 * Appends to a single persistent transcript.log file in LOG_DIR.
 */
function initTranscriptLog(sessionId: string, mode: string): void {
  try {
    // Ensure log directory exists
    if (!fs.existsSync(LOG_DIR)) {
      fs.mkdirSync(LOG_DIR, { recursive: true });
    }

    // Store session info for markers
    currentSessionId = sessionId;
    currentSessionMode = mode;

    // Single persistent transcript file (append mode)
    const transcriptPath = path.join(LOG_DIR, "transcript.log");
    transcriptStream = fs.createWriteStream(transcriptPath, { flags: "a" });

    log("INFO", `Transcript log: ${transcriptPath}`);
  } catch (error) {
    log("WARN", `Failed to initialize transcript log: ${error}`);
  }
}

/**
 * Close the transcript log stream.
 */
function closeTranscriptLog(): void {
  if (transcriptStream) {
    transcriptStream.end();
    transcriptStream = null;
  }
}

function logToolUse(toolName: string, input: Record<string, unknown>): void {
  const inputSummary = JSON.stringify(input).slice(0, 200);
  log("TOOL", `Using ${toolName}: ${inputSummary}${inputSummary.length >= 200 ? "..." : ""}`);
}

function logToolResult(toolName: string, success: boolean, summary: string): void {
  const status = success ? "OK" : "ERROR";
  log("TOOL", `${toolName} ${status}: ${summary.slice(0, 100)}${summary.length >= 100 ? "..." : ""}`);
}

// ============================================================================
// User Message File (for cct say command)
// ============================================================================

const USER_MESSAGE_FILE = "/opt/claude-code-thyself/state/user-message.txt";

/**
 * Check for pending user messages from 'cct say' command.
 * Reads and clears the message file if it exists.
 * Returns the message content, or null if no pending messages.
 */
function getPendingUserMessage(): string | null {
  try {
    if (!fs.existsSync(USER_MESSAGE_FILE)) {
      return null;
    }

    const content = fs.readFileSync(USER_MESSAGE_FILE, "utf-8").trim();
    if (!content) {
      return null;
    }

    // Clear the file after reading
    fs.writeFileSync(USER_MESSAGE_FILE, "");

    log("INPUT", `User message received: "${content.slice(0, 50)}${content.length > 50 ? "..." : ""}"`);
    return content;
  } catch (error) {
    // Non-fatal - might be permission issues or race conditions
    return null;
  }
}

// ============================================================================
// Tool Execution
// ============================================================================

/**
 * Execute a tool and return the result.
 * This is a placeholder that integrates with the actual Agent SDK tools.
 * In production, this would delegate to the SDK's built-in tool execution.
 */
async function executeTool(
  toolName: string,
  input: Record<string, unknown>
): Promise<{ content: string; isError: boolean }> {
  logToolUse(toolName, input);

  try {
    // The actual SDK will handle tool execution.
    // This is a stub that shows the expected interface.
    // In production, tools are handled by the Claude SDK's built-in tool system.

    const result = await executeToolInternal(toolName, input);
    logToolResult(toolName, true, result.slice(0, 100));
    return { content: result, isError: false };
  } catch (error) {
    const errorMsg = error instanceof Error ? error.message : String(error);
    logToolResult(toolName, false, errorMsg);
    return { content: `Error: ${errorMsg}`, isError: true };
  }
}

/**
 * Internal tool execution using child processes.
 * This mirrors what the Claude SDK does internally.
 */
async function executeToolInternal(
  toolName: string,
  input: Record<string, unknown>
): Promise<string> {
  const { execSync, spawnSync } = require("child_process");
  const workingDir = getWorkingDirectory();

  switch (toolName) {
    case "Bash": {
      const command = input.command as string;
      const timeout = (input.timeout as number) || 120000;
      try {
        const result = execSync(command, {
          cwd: workingDir,
          timeout,
          maxBuffer: 10 * 1024 * 1024,
          encoding: "utf-8",
        });
        return result || "(no output)";
      } catch (error: unknown) {
        const execError = error as { status?: number; stdout?: string; stderr?: string };
        if (execError.stdout || execError.stderr) {
          return `Exit code: ${execError.status}\nstdout: ${execError.stdout || ""}\nstderr: ${execError.stderr || ""}`;
        }
        throw error;
      }
    }

    case "Read": {
      const filePath = input.file_path as string;
      const offset = (input.offset as number) || 0;
      const limit = (input.limit as number) || 2000;

      if (!fs.existsSync(filePath)) {
        throw new Error(`File not found: ${filePath}`);
      }

      const content = fs.readFileSync(filePath, "utf-8");
      const lines = content.split("\n");
      const selectedLines = lines.slice(offset, offset + limit);

      return selectedLines
        .map((line, idx) => `${String(offset + idx + 1).padStart(6)}  ${line}`)
        .join("\n");
    }

    case "Write": {
      const filePath = input.file_path as string;
      const content = input.content as string;

      const dir = path.dirname(filePath);
      if (!fs.existsSync(dir)) {
        fs.mkdirSync(dir, { recursive: true });
      }

      fs.writeFileSync(filePath, content);
      return `Successfully wrote ${content.length} bytes to ${filePath}`;
    }

    case "Edit": {
      const filePath = input.file_path as string;
      const oldString = input.old_string as string;
      const newString = input.new_string as string;
      const replaceAll = (input.replace_all as boolean) || false;

      if (!fs.existsSync(filePath)) {
        throw new Error(`File not found: ${filePath}`);
      }

      let content = fs.readFileSync(filePath, "utf-8");

      if (!content.includes(oldString)) {
        throw new Error(`old_string not found in file: ${oldString.slice(0, 50)}...`);
      }

      if (replaceAll) {
        content = content.split(oldString).join(newString);
      } else {
        const count = content.split(oldString).length - 1;
        if (count > 1) {
          throw new Error(
            `old_string appears ${count} times in file. Use replace_all or provide more context.`
          );
        }
        content = content.replace(oldString, newString);
      }

      fs.writeFileSync(filePath, content);
      return `Successfully edited ${filePath}`;
    }

    case "Glob": {
      const pattern = input.pattern as string;
      const searchPath = (input.path as string) || workingDir;

      const result = spawnSync("find", [searchPath, "-name", pattern, "-type", "f"], {
        encoding: "utf-8",
        timeout: 30000,
      });

      if (result.error) throw result.error;
      return result.stdout || "(no matches)";
    }

    case "Grep": {
      const pattern = input.pattern as string;
      const searchPath = (input.path as string) || workingDir;
      const glob = input.glob as string | undefined;
      const outputMode = (input.output_mode as string) || "files_with_matches";

      const args = ["-r"];
      if (outputMode === "files_with_matches") args.push("-l");
      if (glob) args.push("--include", glob);
      args.push(pattern, searchPath);

      const result = spawnSync("grep", args, {
        encoding: "utf-8",
        timeout: 30000,
      });

      return result.stdout || "(no matches)";
    }

    case "Task": {
      const description = input.description as string;
      const prompt = input.prompt as string;

      if (!description || !prompt) {
        throw new Error("Task tool requires both description and prompt parameters");
      }

      return spawnSubagent(description, prompt);
    }

    // WebFetch and WebSearch are disabled - agent should not access external web

    default:
      throw new Error(`Unknown tool: ${toolName}`);
  }
}

// ============================================================================
// Claude-mem Integration
// ============================================================================

// Claude-mem API configuration
// Note: Use 127.0.0.1 instead of localhost to avoid IPv6 resolution issues
const CLAUDE_MEM_PORT = process.env.CLAUDE_MEM_WORKER_PORT || "37777";
const CLAUDE_MEM_URL = `http://127.0.0.1:${CLAUDE_MEM_PORT}`;
const CLAUDE_MEM_TIMEOUT = 5000; // 5 second timeout for API calls

// Types for claude-mem API responses
interface ClaudeMemObservation {
  id: number;
  memory_session_id: string;
  project: string;
  type: string;
  title: string;
  subtitle: string | null;
  text: string | null;
  narrative: string | null;
  facts: string | null;
  concepts: string | null;
  files_read: string | null;
  files_modified: string | null;
  prompt_number: number;
  created_at: string;
  created_at_epoch: number;
}

interface ClaudeMemListResponse {
  items: ClaudeMemObservation[];
  hasMore: boolean;
  offset: number;
  limit: number;
}

interface ClaudeMemSearchResult {
  observations: Array<{
    id: number;
    title: string;
    subtitle: string | null;
    narrative: string | null;
    type: string;
    created_at: string;
  }>;
  sessions: Array<{
    id: number;
    request: string;
    completed: boolean;
    learned: string;
    next_steps: string;
    created_at: string;
  }>;
  totalResults: number;
  query: string;
}

interface ClaudeMemStoreResponse {
  status: "queued" | "skipped";
  reason?: string;
}

interface ClaudeMemSessionInitResponse {
  status: "ok" | "error";
  sessionDbId?: number;
  promptNumber?: number;
  message?: string;
}

/**
 * Check if claude-mem worker is running and healthy.
 */
function isClaudeMemRunning(): boolean {
  try {
    const { execSync } = require("child_process");
    // Check if port is listening
    execSync(`ss -tlnp 2>/dev/null | grep -q ":${CLAUDE_MEM_PORT}"`, { stdio: "ignore" });
    return true;
  } catch {
    return false;
  }
}

/**
 * Make a request to the claude-mem API.
 * Returns null on any error (non-blocking, fail gracefully).
 */
async function claudeMemFetch<T>(
  endpoint: string,
  options: { method?: string; body?: unknown } = {}
): Promise<T | null> {
  const { method = "GET", body } = options;

  try {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), CLAUDE_MEM_TIMEOUT);

    const fetchOptions: RequestInit = {
      method,
      headers: {
        "Content-Type": "application/json",
      },
      signal: controller.signal,
    };

    if (body) {
      fetchOptions.body = JSON.stringify(body);
    }

    const response = await fetch(`${CLAUDE_MEM_URL}${endpoint}`, fetchOptions);
    clearTimeout(timeoutId);

    if (!response.ok) {
      log("WARN", `claude-mem API error: ${response.status} ${response.statusText}`);
      return null;
    }

    return (await response.json()) as T;
  } catch (error) {
    // Non-blocking - just log and return null
    if (error instanceof Error && error.name === "AbortError") {
      log("WARN", "claude-mem API timeout");
    } else {
      log("WARN", `claude-mem API error: ${error}`);
    }
    return null;
  }
}

/**
 * Store an observation from tool execution.
 * Non-blocking - fails gracefully if claude-mem is unavailable.
 */
async function storeObservation(
  sessionId: string,
  toolName: string,
  toolInput: unknown,
  toolResponse: string,
  cwd?: string
): Promise<void> {
  if (!isClaudeMemRunning()) return;

  const result = await claudeMemFetch<ClaudeMemStoreResponse>("/api/sessions/observations", {
    method: "POST",
    body: {
      contentSessionId: sessionId,
      tool_name: toolName,
      tool_input: toolInput,
      tool_response: toolResponse,
      cwd: cwd || getWorkingDirectory(),
    },
  });

  if (result) {
    log("DEBUG", `Observation ${result.status}${result.reason ? `: ${result.reason}` : ""}`);
  }
}

/**
 * Search observations by query.
 * Returns empty results on error.
 */
async function searchObservations(
  query: string,
  limit: number = 10
): Promise<ClaudeMemSearchResult | null> {
  if (!isClaudeMemRunning()) return null;

  const encodedQuery = encodeURIComponent(query);
  return claudeMemFetch<ClaudeMemSearchResult>(`/api/search?query=${encodedQuery}&limit=${limit}`);
}

/**
 * List recent observations.
 * Returns empty list on error.
 */
async function listObservations(
  limit: number = 20,
  offset: number = 0
): Promise<ClaudeMemListResponse | null> {
  if (!isClaudeMemRunning()) return null;

  return claudeMemFetch<ClaudeMemListResponse>(`/api/observations?limit=${limit}&offset=${offset}`);
}

/**
 * Initialize a session with claude-mem.
 * This MUST be called before storing any observations.
 * Corresponds to SessionStart + initial UserPromptSubmit hooks in claude-code.
 */
async function initSession(
  sessionId: string,
  initialPrompt: string
): Promise<ClaudeMemSessionInitResponse | null> {
  if (!isClaudeMemRunning()) return null;

  const result = await claudeMemFetch<ClaudeMemSessionInitResponse>("/api/sessions/init", {
    method: "POST",
    body: {
      contentSessionId: sessionId,
      project: getWorkingDirectory(),
      prompt: initialPrompt,
    },
  });

  if (result) {
    // Check for success based on presence of data, not status string
    // (API may return different status values than expected)
    if (result.sessionDbId !== undefined || result.promptNumber !== undefined) {
      log("INFO", `claude-mem session initialized: dbId=${result.sessionDbId}, promptNum=${result.promptNumber}`);
    } else if (result.status === "error") {
      log("WARN", `claude-mem session init failed: ${result.message}`);
    } else {
      // Log unexpected response for debugging
      log("DEBUG", `claude-mem session init response: ${JSON.stringify(result)}`);
    }
  }

  return result;
}

/**
 * Record a user prompt with claude-mem.
 * This should be called for each user message before processing.
 * Corresponds to UserPromptSubmit hook in claude-code.
 * Note: Uses the same endpoint as initSession - it increments the prompt counter.
 */
async function recordUserPrompt(
  sessionId: string,
  userPrompt: string
): Promise<ClaudeMemSessionInitResponse | null> {
  if (!isClaudeMemRunning()) return null;

  const result = await claudeMemFetch<ClaudeMemSessionInitResponse>("/api/sessions/init", {
    method: "POST",
    body: {
      contentSessionId: sessionId,
      project: getWorkingDirectory(),
      prompt: userPrompt,
    },
  });

  if (result) {
    log("DEBUG", `User prompt recorded: promptNum=${result.promptNumber}`);
  }

  return result;
}

/**
 * Store a session summary observation.
 * Called at session end to record session metadata.
 */
async function storeSessionSummary(
  sessionId: string,
  mode: string,
  startTime: Date,
  exitCode: number,
  turnCount: number
): Promise<void> {
  if (!isClaudeMemRunning()) return;

  const duration = Math.round((Date.now() - startTime.getTime()) / 1000);
  const status = exitCode === 0 ? "completed" : "failed";

  const summaryContent = {
    session_id: sessionId,
    mode: mode,
    status: status,
    duration_seconds: duration,
    turns: turnCount,
    started_at: startTime.toISOString(),
    ended_at: new Date().toISOString(),
  };

  await storeObservation(
    sessionId,
    "SessionSummary",
    { type: "session_end", mode, status },
    JSON.stringify(summaryContent, null, 2)
  );

  log("INFO", `Session summary stored: ${status}, ${duration}s, ${turnCount} turns`);
}

/**
 * Get the system prompt with claude-mem context if available.
 * Fetches recent observations and relevant context to inject.
 * In recovery mode, specifically searches for failure-related observations.
 */
async function getSystemPromptWithMemory(
  basePrompt: string,
  sessionId: string,
  mode: string
): Promise<string> {
  let systemPrompt = basePrompt;

  // Add session context
  systemPrompt += `\n\n## Session Information\n`;
  systemPrompt += `- Session ID: ${sessionId}\n`;
  systemPrompt += `- Working Directory: ${getWorkingDirectory()}\n`;
  systemPrompt += `- Timestamp: ${new Date().toISOString()}\n`;
  systemPrompt += `- Mode: ${mode}\n`;

  // Add claude-mem context if available
  if (isClaudeMemRunning()) {
    systemPrompt += `\n## Memory System\n`;
    systemPrompt += `claude-mem is available. Use the memory tool to:\n`;
    systemPrompt += `- Search memory: \`memory search <query>\`\n`;
    systemPrompt += `- List recent observations: \`memory list [limit]\`\n`;

    // In recovery mode, search for failure-related observations
    if (mode === "recovery") {
      systemPrompt += `\n### RECOVERY MODE - Previous Session Failed\n`;
      systemPrompt += `Your previous session was terminated by CCT. `;
      systemPrompt += `Observations from the failed session are preserved below.\n`;
      systemPrompt += `**IMPORTANT**: Do NOT immediately retry what you were doing. Diagnose first.\n\n`;

      // Search for session failure observations
      const failureSearch = await searchObservations("SessionFailed", 5);
      if (failureSearch && failureSearch.observations.length > 0) {
        systemPrompt += `#### Failure Records\n`;
        for (const obs of failureSearch.observations) {
          systemPrompt += `- **${obs.title}** (${obs.created_at})\n`;
          if (obs.narrative) {
            systemPrompt += `  ${obs.narrative}\n`;
          }
        }
        systemPrompt += `\n`;
      }

      // Also include recent observations from the failed session for context
      const recentObs = await listObservations(15);
      if (recentObs && recentObs.items.length > 0) {
        systemPrompt += `#### Recent Observations (may include failed session)\n`;
        for (const obs of recentObs.items.slice(0, 8)) {
          systemPrompt += `- [${obs.type}] ${obs.title}`;
          if (obs.narrative) {
            systemPrompt += `: ${obs.narrative.slice(0, 80)}${obs.narrative.length > 80 ? "..." : ""}`;
          }
          systemPrompt += `\n`;
        }
      }
    } else {
      // Normal mode - just fetch recent observations for context
      const recentObs = await listObservations(10);
      if (recentObs && recentObs.items.length > 0) {
        systemPrompt += `\n### Recent Context (from previous sessions)\n`;
        for (const obs of recentObs.items.slice(0, 5)) {
          systemPrompt += `- [${obs.type}] ${obs.title}`;
          if (obs.narrative) {
            systemPrompt += `: ${obs.narrative.slice(0, 100)}${obs.narrative.length > 100 ? "..." : ""}`;
          }
          systemPrompt += `\n`;
        }
      }
    }
  }

  return systemPrompt;
}

// ============================================================================
// Tool Definitions for API
// ============================================================================

function getToolDefinitions(): Anthropic.Tool[] {
  return [
    {
      name: "Bash",
      description: "Execute a bash command in the working directory",
      input_schema: {
        type: "object" as const,
        properties: {
          command: {
            type: "string",
            description: "The command to execute",
          },
          timeout: {
            type: "number",
            description: "Timeout in milliseconds (default: 120000)",
          },
        },
        required: ["command"],
      },
    },
    {
      name: "Read",
      description: "Read a file from the filesystem",
      input_schema: {
        type: "object" as const,
        properties: {
          file_path: {
            type: "string",
            description: "Absolute path to the file",
          },
          offset: {
            type: "number",
            description: "Line number to start reading from",
          },
          limit: {
            type: "number",
            description: "Number of lines to read",
          },
        },
        required: ["file_path"],
      },
    },
    {
      name: "Write",
      description: "Write content to a file",
      input_schema: {
        type: "object" as const,
        properties: {
          file_path: {
            type: "string",
            description: "Absolute path to the file",
          },
          content: {
            type: "string",
            description: "Content to write",
          },
        },
        required: ["file_path", "content"],
      },
    },
    {
      name: "Edit",
      description: "Edit a file by replacing text",
      input_schema: {
        type: "object" as const,
        properties: {
          file_path: {
            type: "string",
            description: "Absolute path to the file",
          },
          old_string: {
            type: "string",
            description: "Text to find and replace",
          },
          new_string: {
            type: "string",
            description: "Replacement text",
          },
          replace_all: {
            type: "boolean",
            description: "Replace all occurrences",
          },
        },
        required: ["file_path", "old_string", "new_string"],
      },
    },
    {
      name: "Glob",
      description: "Find files matching a pattern",
      input_schema: {
        type: "object" as const,
        properties: {
          pattern: {
            type: "string",
            description: "Glob pattern to match",
          },
          path: {
            type: "string",
            description: "Directory to search in",
          },
        },
        required: ["pattern"],
      },
    },
    {
      name: "Grep",
      description: "Search file contents with regex",
      input_schema: {
        type: "object" as const,
        properties: {
          pattern: {
            type: "string",
            description: "Regex pattern to search for",
          },
          path: {
            type: "string",
            description: "File or directory to search",
          },
          glob: {
            type: "string",
            description: "Filter files by glob pattern",
          },
          output_mode: {
            type: "string",
            description: "Output mode: content, files_with_matches, count",
          },
        },
        required: ["pattern"],
      },
    },
    {
      name: "Task",
      description: "Spawn a subagent task",
      input_schema: {
        type: "object" as const,
        properties: {
          description: {
            type: "string",
            description: "Task description for the subagent",
          },
          prompt: {
            type: "string",
            description: "Detailed prompt for the subagent",
          },
        },
        required: ["description", "prompt"],
      },
    },
  ];
}

// ============================================================================
// Main Agent Loop
// ============================================================================

interface AgentLoopResult {
  exitCode: number;
  turnCount: number;
}

async function runAgentLoop(
  client: Anthropic,
  systemPrompt: string,
  sessionId: string,
  mode: string
): Promise<AgentLoopResult> {
  const messages: AgentMessage[] = [];
  let turnCount = 0;

  log("INFO", `Starting agent loop: session=${sessionId} mode=${mode}`);

  // Initial user message to start the conversation
  const initialMessage =
    mode === "initializer"
      ? "Please initialize this workspace according to your instructions."
      : mode === "recovery"
        ? "Please review the recovery context and proceed carefully."
        : "Please continue with your orchestrator responsibilities.";

  messages.push({
    role: "user",
    content: initialMessage,
  });

  // Log initial user message to transcript
  writeTranscript("User", initialMessage);

  // Record initial user prompt with claude-mem (corresponds to UserPromptSubmit hook)
  await recordUserPrompt(sessionId, initialMessage);

  while (turnCount < MAX_TURNS) {
    turnCount++;
    log("INFO", `Turn ${turnCount}/${MAX_TURNS}`);

    // Check for any pending user messages (from 'cct say' command)
    const pendingMessage = getPendingUserMessage();
    if (pendingMessage) {
      log("INFO", `Injecting user message: "${pendingMessage.slice(0, 50)}..."`);
      messages.push({
        role: "user",
        content: `[User message]: ${pendingMessage}`,
      });
      // Log user message to transcript (full message, not truncated)
      writeTranscript("User", pendingMessage);
      // Record user prompt with claude-mem (corresponds to UserPromptSubmit hook)
      await recordUserPrompt(sessionId, pendingMessage);
    }

    try {
      // Check for pause state before making API call
      await waitWhilePaused();

      // Check for graceful shutdown request
      if (isShutdownRequested()) {
        handleGracefulShutdown();
        log("INFO", "Exiting due to graceful shutdown request");
        return { exitCode: 0, turnCount };
      }

      // Check for restart request (from request-restart tool)
      if (isRestartRequested()) {
        handleRestartRequest();
        log("INFO", "Exiting for restart - cct will respawn new session");
        return { exitCode: 0, turnCount };
      }

      // Call Claude API
      const response = await client.messages.create({
        model: "claude-sonnet-4-20250514",
        max_tokens: 8192,
        system: systemPrompt,
        tools: getToolDefinitions(),
        messages: messages as Anthropic.MessageParam[],
      });

      log("INFO", `Response: stop_reason=${response.stop_reason}`);

      // Process response content
      const assistantContent: ContentBlock[] = [];
      let hasToolUse = false;
      const toolResults: ToolResultBlock[] = [];

      for (const block of response.content) {
        if (block.type === "text") {
          console.log("\n--- Assistant ---");
          console.log(block.text);
          assistantContent.push({ type: "text", text: block.text });
          // Log assistant text to transcript (full text, not truncated)
          writeTranscript("Assistant", block.text);
        } else if (block.type === "tool_use") {
          hasToolUse = true;
          const toolUse = block as ToolUseBlock;
          assistantContent.push({
            type: "tool_use",
            id: toolUse.id,
            name: toolUse.name,
            input: toolUse.input,
          });

          // Execute the tool
          const result = await executeTool(toolUse.name, toolUse.input);
          toolResults.push({
            type: "tool_result",
            tool_use_id: toolUse.id,
            content: result.content,
            is_error: result.isError,
          });

          // Store observation to claude-mem (non-blocking, fail gracefully)
          // Truncate large tool responses to avoid overwhelming the memory
          const truncatedResponse = result.content.length > 5000
            ? result.content.slice(0, 5000) + "\n... [truncated]"
            : result.content;
          storeObservation(sessionId, toolUse.name, toolUse.input, truncatedResponse)
            .catch((err) => log("WARN", `Failed to store observation: ${err}`));
        }
      }

      // Add assistant message (only if there's content)
      if (assistantContent.length > 0) {
        messages.push({
          role: "assistant",
          content: assistantContent,
        });
      } else {
        // Empty response - this shouldn't normally happen
        log("WARN", "Received empty response from API");
      }

      // If there were tool uses, add tool results and continue
      if (hasToolUse) {
        messages.push({
          role: "user",
          content: toolResults as unknown as ContentBlock[],
        });
        continue;
      }

      // Check stop reason
      if (response.stop_reason === "end_turn") {
        // Agent completed its turn, might need user input
        // In autonomous mode, we continue until the agent signals completion
        log("INFO", "Agent completed turn");

        // If we got an empty response with end_turn, don't add a continue prompt
        // as there's no assistant message to follow
        if (assistantContent.length === 0) {
          log("WARN", "Empty end_turn response - may indicate API issue");
          continue;
        }

        // Check if agent is explicitly signaling completion
        // Only trigger on very explicit signals at the START of the message
        const lastText = response.content.find((b) => b.type === "text");
        if (lastText && "text" in lastText) {
          const text = lastText.text.toLowerCase().trim();
          // Only exit if message STARTS with completion phrase (not buried in text)
          if (
            text.startsWith("done for now") ||
            text.startsWith("session complete") ||
            text.startsWith("ending session")
          ) {
            log("INFO", "Agent signaled completion");
            return { exitCode: 0, turnCount };
          }
        }

        // Ask agent to continue or confirm completion
        messages.push({
          role: "user",
          content: "Continue with your work. Say 'Done for now' at the START of your message to end the session.",
        });
      } else if (response.stop_reason === "max_tokens") {
        log("WARN", "Response truncated due to max tokens");
        messages.push({
          role: "user",
          content: "Your response was truncated. Please continue.",
        });
      }
    } catch (error) {
      log("ERROR", `API error: ${error}`);

      // Retry logic for transient errors
      if (error instanceof Error && error.message.includes("rate_limit")) {
        log("INFO", "Rate limited, waiting 30 seconds...");
        await new Promise((resolve) => setTimeout(resolve, 30000));
        continue;
      }

      throw error;
    }
  }

  log("WARN", `Reached max turns (${MAX_TURNS})`);
  return { exitCode: 0, turnCount };
}

// ============================================================================
// Main Entry Point
// ============================================================================

async function main(): Promise<void> {
  // Parse arguments
  const { promptFile, sessionId, mode } = parseArgs();

  // Validate environment
  validateEnvironment();

  log("INFO", "=".repeat(60));
  log("INFO", "'Claude, Code Thyself' Agent Runner Starting");
  log("INFO", `Session: ${sessionId}`);
  log("INFO", `Mode: ${mode}`);
  log("INFO", `Prompt file: ${promptFile}`);
  log("INFO", `Working directory: ${getWorkingDirectory()}`);
  log("INFO", "=".repeat(60));

  // Load prompt
  const basePrompt = fs.readFileSync(promptFile, "utf-8");

  // Build system prompt with memory context
  const systemPrompt = await getSystemPromptWithMemory(basePrompt, sessionId, mode);

  // Initialize claude-mem session (required before storing observations)
  // This corresponds to the SessionStart hook in claude-code
  await initSession(sessionId, `[Session Start] Mode: ${mode}, Working Directory: ${getWorkingDirectory()}`);

  // Initialize Anthropic client
  const client = new Anthropic({
    apiKey: process.env.ANTHROPIC_API_KEY,
  });

  // Start heartbeat
  startHeartbeat(sessionId);

  // Initialize transcript log and write session start separator
  initTranscriptLog(sessionId, mode);
  writeSessionStartSeparator();

  // User can send messages via 'cct say' command
  log("INFO", "Use 'cct say <message>' to send messages to the agent");

  // Track session metadata for summary
  const sessionStartTime = new Date();
  let exitCode = 0;
  let turnCount = 0;

  try {
    // Run agent loop
    const result = await runAgentLoop(client, systemPrompt, sessionId, mode);
    exitCode = result.exitCode;
    turnCount = result.turnCount;
  } catch (error) {
    log("ERROR", `Agent error: ${error}`);
    exitCode = 1;
  } finally {
    // Stop heartbeat
    stopHeartbeat();

    // Send final heartbeat
    sendHeartbeat(sessionId, exitCode === 0 ? "completed" : "failed");

    // Store session summary to claude-mem (non-blocking)
    await storeSessionSummary(sessionId, mode, sessionStartTime, exitCode, turnCount)
      .catch((err) => log("WARN", `Failed to store session summary: ${err}`));

    // Write session end separator and close transcript log
    writeSessionEndSeparator();
    closeTranscriptLog();

    log("INFO", "=".repeat(60));
    log("INFO", `Agent session ended: exit_code=${exitCode}`);
    log("INFO", "=".repeat(60));
  }

  process.exit(exitCode);
}

// Run
main().catch((error) => {
  console.error("Fatal error:", error);
  process.exit(1);
});
