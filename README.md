# Build Multi-Agent Systems with Google ADK (`adk-multiagent-systems-genai106`)

Complete end-to-end implementation of multi-agent orchestration using **Google Agent Development Kit (ADK)** and **Vertex AI (Gemini)**.

This project demonstrates how to build modular, stateful, and scalable multi-agent workflows using:
- **Hierarchical Agent Trees** (`root_agent` -> `sub_agents` & peer-to-peer transfers)
- **Shared Session State** (`ToolContext` & `{key?}` state templating)
- **`SequentialAgent`** (linear step-by-step orchestration)
- **`LoopAgent`** (iterative research, writing, and critique cycles with `exit_loop`)
- **`ParallelAgent`** (concurrent fan-out and gather report generation)

---

## Architecture Overview

```text
1. parent_and_subagents (Hierarchical Delegation + Session State)
   └── steering (root_agent)
       ├── travel_brainstormer (Destination discovery)
       └── attractions_planner (Itinerary builder + save_attractions_to_state)

2. workflow_agents (Sequential + Loop + Parallel Pipeline)
   └── greeter (root_agent — captures PROMPT in state)
       └── film_concept_team (SequentialAgent)
           ├── writers_room (LoopAgent, max_iterations=5)
           │   ├── researcher (Wikipedia tool -> state["research"])
           │   ├── screenwriter (Drafts script -> state["PLOT_OUTLINE"])
           │   └── critic (Reviews draft -> state["CRITICAL_FEEDBACK"] or exit_loop)
           ├── preproduction_team (ParallelAgent)
           │   ├── box_office_researcher (-> state["box_office_report"])
           │   └── casting_agent (-> state["casting_report"])
           └── file_writer (Exports final pitch to movie_pitches/*.txt)
```

---

## Prerequisites

- A **Google Cloud Project** with the **Vertex AI API** enabled (or a Gemini API key from Google AI Studio).
- **Google Cloud Shell** (recommended) or a local terminal with Python 3.10+.

---

## Step-by-Step User Guide (Tasks 1 to 6)

### Task 1: Clone the Repository & Run Automated Setup
1. Open **Google Cloud Shell** and clone this repository:
   ```bash
   git clone https://github.com/yashwantsingh4115/adk-multiagent-systems-genai106.git
   cd adk-multiagent-systems-genai106
   ```
2. Make the setup script executable and run it:
   ```bash
   chmod +x run_all.sh
   ./run_all.sh
   ```
   **What this script automates:**
   - Creates the complete `adk_multiagent_systems` project structure and helper utilities.
   - Installs `google-adk[otel-gcp]==1.30.0` and required Python packages.
   - Configures `.env` files with your active `GOOGLE_CLOUD_PROJECT` and `MODEL=gemini-2.5-flash`.
   - Deploys all agent code for Tasks 2 through 6.

---

### Task 2: Explore Parent, Sub-Agent & Peer Transfers (CLI)
Verify how the `steering` root agent routes conversations to `travel_brainstormer` and `attractions_planner`, and how peer agents transfer control between each other.

1. Start the ADK CLI:
   ```bash
   cd adk_multiagent_systems
   adk run parent_and_subagents
   ```
2. Follow this conversation flow at the `[user]:` prompt:
   - **Step 1:** `hello` *(Root agent `[steering]` greets you)*
   - **Step 2:** `I could use some help deciding.` *(Transfers to `[travel_brainstormer]`)*
   - **Step 3:** `I would like to go to Japan.` *(Transfers to `[attractions_planner]`)*
   - **Step 4:** `Actually I don't know what country to visit.` *(Peer transfer back to `[travel_brainstormer]`)*
   - **Step 5:** `exit` *(Ends the CLI session)*

---

### Task 3: Store & Retrieve Session State (ADK Web UI)
Verify how agents save user choices into session state via `ToolContext` (`save_attractions_to_state`) and read them back using `{ attractions? }`.

1. Launch the ADK Web UI:
   ```bash
   adk web --allow_origins "regex:https://.*\.cloudshell\.dev" --reload_agents
   ```
2. Open **`http://127.0.0.1:8000`** in your browser and select **`parent_and_subagents`** from the top-left dropdown.
3. Run this conversation:
   - Send: `hello`
   - Send: `I'd like to go to Egypt.`
   - Send: `I'll go to the Sphinx` *(Click the tool checkmark badge to inspect `state_delta`)*
   - Select another attraction (e.g., `I want to see the Pyramids of Giza`) and verify both entries in the **State** tab.
   - Send: `What is on my list?` *(Agent outputs your saved attractions as a bulleted list)*

---

### Task 4: Sequential Workflow (`SequentialAgent`)
Test the end-to-end `film_concept_team` sequential pipeline.

1. In the ADK Web UI, select **`workflow_agents`** and click **+ New Session** (top right).
2. Send: `hello`
3. Enter a historical figure: `Ada Lovelace`
4. The workflow automatically executes `writers_room` -> `preproduction_team` -> `file_writer` and saves the pitch inside `adk_multiagent_systems/movie_pitches/`.

---

### Task 5: Iterative Refinement (`LoopAgent`)
Test the `writers_room` (`LoopAgent`, `max_iterations=5`) with an open-ended character description.

1. Click **+ New Session** in **`workflow_agents`**.
2. Send: `hello`
3. Enter a general concept: `a cartographer (a map maker)`
4. Observe how `researcher`, `screenwriter`, and `critic` iterate across loops—refining the script using `CRITICAL_FEEDBACK` until `critic` calls `exit_loop`.

---

### Task 6: Concurrent Report Generation (`ParallelAgent`)
Verify concurrent fan-out/gather execution via `preproduction_team` (`ParallelAgent`), running `box_office_researcher` and `casting_agent` in parallel.

1. Click **+ New Session** in **`workflow_agents`**.
2. Send: `hello`
3. Enter: `that actress who invented the technology for wifi`
4. Inspect the event graph in the Web UI to see both pre-production agents execute concurrently, then open the generated `.txt` file in `adk_multiagent_systems/movie_pitches/` to view the complete pitch (Plot Outline + Box Office Report + Casting Report).

---

## Troubleshooting

- **Port 8000 already in use:** Stop any running server with `Ctrl + C`, or launch on another port:
  ```bash
  adk web --port 8001 --allow_origins "regex:https://.*\.cloudshell\.dev" --reload_agents
  ```
- **Running Locally Without Vertex AI:** In both `.env` files, set `GOOGLE_GENAI_USE_VERTEXAI=FALSE` and add `GOOGLE_API_KEY=<your-gemini-api-key>`.
