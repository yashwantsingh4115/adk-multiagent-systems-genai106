mkdir -p ~/adk-multiagent-systems-genai106
cd ~/adk-multiagent-systems-genai106

# 1. .gitignore
cat << 'EOF' > .gitignore
**/.env
**/__pycache__/
**/movie_pitches/
*.pyc
EOF

# 2. Standalone run_all.sh (No external GCS bucket required)
cat << 'EOF' > run_all.sh
#!/bin/bash
set -e

echo "=== [TASK 1] Creating Project Structure & Installing Dependencies ==="
mkdir -p adk_multiagent_systems/parent_and_subagents \
         adk_multiagent_systems/workflow_agents \
         adk_multiagent_systems/adk_utils

cat << 'REQEOF' > adk_multiagent_systems/requirements.txt
google-adk[otel-gcp]==1.30.0
google-cloud-logging
python-dotenv
wikipedia
langchain-community
REQEOF

export PATH=$PATH:"/home/${USER}/.local/bin"
python3 -m pip install -q -r adk_multiagent_systems/requirements.txt

# Helper modules (__init__.py, callback_logging.py, adk_utils/plugins.py)
echo "from . import agent" > adk_multiagent_systems/parent_and_subagents/__init__.py
echo "from . import agent" > adk_multiagent_systems/workflow_agents/__init__.py
touch adk_multiagent_systems/adk_utils/__init__.py

cat << 'LOGEOF' > adk_multiagent_systems/callback_logging.py
import logging
from google.adk.agents.callback_context import CallbackContext
from google.adk.models import LlmRequest, LlmResponse

def log_query_to_model(callback_context: CallbackContext, llm_request: LlmRequest):
    if llm_request.contents:
        last = llm_request.contents[-1]
        if last.role == "user" and last.parts:
            logging.info(f"[{callback_context.agent_name}] Query: {last.parts[0].text}")

def log_model_response(callback_context: CallbackContext, llm_response: LlmResponse):
    if llm_response.content and llm_response.content.parts:
        logging.info(f"[{callback_context.agent_name}] Response: {llm_response.content.parts[0].text}")
LOGEOF

cat << 'PLGEOF' > adk_multiagent_systems/adk_utils/plugins.py
from google.adk.plugins import BasePlugin

class Graceful429Plugin(BasePlugin):
    def __init__(self, name: str = "graceful_429_plugin", fallback_text: dict = None):
        super().__init__(name=name)
        self.fallback_text = fallback_text or {}

    def apply_429_interceptor(self, agent):
        pass
PLGEOF

# Configure .env files
PROJECT_ID=$(gcloud config get-value project 2>/dev/null || echo "your-gcp-project-id")
cat << ENVEOF > adk_multiagent_systems/parent_and_subagents/.env
GOOGLE_GENAI_USE_VERTEXAI=TRUE
GOOGLE_CLOUD_PROJECT=${PROJECT_ID}
GOOGLE_CLOUD_LOCATION=global
MODEL=gemini-2.5-flash
ENVEOF
cp adk_multiagent_systems/parent_and_subagents/.env adk_multiagent_systems/workflow_agents/.env

echo "=== [TASK 2 & 3] Writing Hierarchical Agents & Session State ==="
cat << 'PYEOF' > adk_multiagent_systems/parent_and_subagents/agent.py
import os
import sys
import logging
from typing import List

sys.path.append("..")
from callback_logging import log_query_to_model, log_model_response
from dotenv import load_dotenv
import google.cloud.logging
from google.adk import Agent
from google.adk.models import Gemini
from google.genai import types
from google.adk.tools.tool_context import ToolContext

sys.path.append(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from adk_utils.plugins import Graceful429Plugin
from google.adk.apps.app import App

load_dotenv()
try:
    google.cloud.logging.Client().setup_logging()
except Exception:
    pass

RETRY_OPTIONS = types.HttpRetryOptions(initial_delay=1, max_delay=3, attempts=30)

def save_attractions_to_state(
    tool_context: ToolContext,
    attractions: List[str]
) -> dict[str, str]:
    """Saves the list of attractions to state["attractions"]."""
    existing_attractions = tool_context.state.get("attractions", [])
    tool_context.state["attractions"] = existing_attractions + attractions
    return {"status": "success"}

attractions_planner = Agent(
    name="attractions_planner",
    model=Gemini(model=os.getenv("MODEL", "gemini-2.5-flash"), retry_options=RETRY_OPTIONS),
    description="Build a list of attractions to visit in a country.",
    instruction="""
- Provide the user options for attractions to visit within their selected country.
- When they reply, use your tool to save their selected attraction
  and then provide more possible attractions.
- If they ask to view the list, provide a bulleted list of
  { attractions? } and then suggest some more.
        """,
    before_model_callback=log_query_to_model,
    after_model_callback=log_model_response,
    tools=[save_attractions_to_state],
)

travel_brainstormer = Agent(
    name="travel_brainstormer",
    model=Gemini(model=os.getenv("MODEL", "gemini-2.5-flash"), retry_options=RETRY_OPTIONS),
    description="Help a user decide what country to visit.",
    instruction="""
        Provide a few suggestions of popular countries for travelers.
        Help a user identify their primary goals of travel:
        adventure, leisure, learning, shopping, or viewing art
        Identify countries that would make great destinations
        based on their priorities.
        """,
    before_model_callback=log_query_to_model,
    after_model_callback=log_model_response,
)

root_agent = Agent(
    name="steering",
    model=Gemini(model=os.getenv("MODEL", "gemini-2.5-flash"), retry_options=RETRY_OPTIONS),
    description="Start a user on a travel adventure.",
    instruction="""
        Ask the user if they know where they'd like to travel
        or if they need some help deciding.
        If they need help deciding, send them to 'travel_brainstormer'.
        If they know what country they'd like to visit,
        send them to the 'attractions_planner'.
        """,
    generate_content_config=types.GenerateContentConfig(temperature=0),
    sub_agents=[travel_brainstormer, attractions_planner],
)

graceful_plugin = Graceful429Plugin(
    name="graceful_429_plugin",
    fallback_text={
        "default": "**[Simulated Response via 429 Graceful Fallback]**\n\nThe API is out of quota. Please retry."
    }
)
graceful_plugin.apply_429_interceptor(root_agent)

app = App(
    name="parent_and_subagents",
    root_agent=root_agent,
    plugins=[graceful_plugin]
)
PYEOF

echo "=== [TASK 4, 5 & 6] Writing Sequential, Loop & Parallel Workflow Agents ==="
cat << 'PYEOF' > adk_multiagent_systems/workflow_agents/agent.py
import os
import logging
import sys
import google.cloud.logging

sys.path.append("..")
from callback_logging import log_query_to_model, log_model_response
from dotenv import load_dotenv

from google.adk import Agent
from google.adk.agents import SequentialAgent, LoopAgent, ParallelAgent
from google.adk.tools.tool_context import ToolContext
from google.adk.tools.langchain_tool import LangchainTool
from google.adk.tools import exit_loop
from google.adk.models import Gemini
from google.genai import types

sys.path.append(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from adk_utils.plugins import Graceful429Plugin
from google.adk.apps.app import App

import wikipedia
from langchain_community.tools import WikipediaQueryRun
from langchain_community.utilities import WikipediaAPIWrapper

wikipedia.set_user_agent("ADK-MultiAgentLab/1.0 (student@qwiklabs.net)")

try:
    google.cloud.logging.Client().setup_logging()
except Exception:
    pass

load_dotenv()

model_name = os.getenv("MODEL", "gemini-2.5-flash")
RETRY_OPTIONS = types.HttpRetryOptions(initial_delay=1, max_delay=3, attempts=30)

def append_to_state(
    tool_context: ToolContext, field: str, response: str
) -> dict[str, str]:
    """Append new output to an existing state key."""
    existing_state = tool_context.state.get(field, [])
    tool_context.state[field] = existing_state + [response]
    logging.info(f"[Added to {field}] {response}")
    return {"status": "success"}

def write_file(
    tool_context: ToolContext,
    directory: str,
    filename: str,
    content: str
) -> dict[str, str]:
    target_path = os.path.join(directory, filename)
    os.makedirs(os.path.dirname(target_path), exist_ok=True)
    with open(target_path, "w") as f:
        f.write(content)
    return {"status": "success"}

box_office_researcher = Agent(
    name="box_office_researcher",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="Considers the box office potential of this film",
    instruction="""
    PLOT_OUTLINE:
    { PLOT_OUTLINE? }

    INSTRUCTIONS:
    Write a report on the box office potential of a movie like that described in PLOT_OUTLINE based on the reported box office performance of other recent films.
    """,
    output_key="box_office_report"
)

casting_agent = Agent(
    name="casting_agent",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="Generates casting ideas for this film",
    instruction="""
    PLOT_OUTLINE:
    { PLOT_OUTLINE? }

    INSTRUCTIONS:
    Generate ideas for casting for the characters described in PLOT_OUTLINE
    by suggesting actors who have received positive feedback from critics and/or
    fans when they have played similar roles.
    """,
    output_key="casting_report"
)

preproduction_team = ParallelAgent(
    name="preproduction_team",
    sub_agents=[box_office_researcher, casting_agent]
)

critic = Agent(
    name="critic",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="Reviews the outline so that it can be improved.",
    instruction="""
    INSTRUCTIONS:
    Consider these questions about the PLOT_OUTLINE:
    - Does it meet a satisfying three-act cinematic structure?
    - Do the characters' struggles seem engaging?
    - Does it feel grounded in a real time period in history?
    - Does it sufficiently incorporate historical details from the RESEARCH?

    If the PLOT_OUTLINE does a good job with these questions, exit the writing loop with your 'exit_loop' tool.
    If significant improvements can be made, use the 'append_to_state' tool to add your feedback to the field 'CRITICAL_FEEDBACK'.
    Explain your decision and briefly summarize the feedback you have provided.

    PLOT_OUTLINE:
    { PLOT_OUTLINE? }

    RESEARCH:
    { research? }
    """,
    before_model_callback=log_query_to_model,
    after_model_callback=log_model_response,
    tools=[append_to_state, exit_loop]
)

screenwriter = Agent(
    name="screenwriter",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="As a screenwriter, write a logline and plot outline for a biopic about a historical character.",
    instruction="""
    INSTRUCTIONS:
    Your goal is to write a logline and three-act plot outline for an inspiring movie about the historical character(s) described by the PROMPT: { PROMPT? }
    
- If there is CRITICAL_FEEDBACK, use those thoughts to improve upon the outline.
- If there is RESEARCH provided, feel free to use details from it, but you are not required to use it all.
- If there is a PLOT_OUTLINE, improve upon it.
- Use the 'append_to_state' tool to write your logline and three-act plot outline to the field 'PLOT_OUTLINE'.
- Summarize what you focused on in this pass.

    PLOT_OUTLINE:
    { PLOT_OUTLINE? }

    RESEARCH:
    { research? }

    CRITICAL_FEEDBACK:
    { CRITICAL_FEEDBACK? }
    """,
    generate_content_config=types.GenerateContentConfig(temperature=0),
    tools=[append_to_state],
)

researcher = Agent(
    name="researcher",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="Answer research questions using Wikipedia.",
    instruction="""
    PROMPT:
    { PROMPT? }
    
    PLOT_OUTLINE:
    { PLOT_OUTLINE? }

    CRITICAL_FEEDBACK:
    { CRITICAL_FEEDBACK? }

    INSTRUCTIONS:
- If there is a CRITICAL_FEEDBACK, use your wikipedia tool to do research to solve those suggestions
- If there is a PLOT_OUTLINE, use your wikipedia tool to do research to add more historical detail
- If these are empty, use your Wikipedia tool to gather facts about the person in the PROMPT
- Use the 'append_to_state' tool to add your research to the field 'research'.
- Summarize what you have learned.
    Now, use your Wikipedia tool to do research.
    """,
    generate_content_config=types.GenerateContentConfig(temperature=0),
    tools=[
        LangchainTool(
            tool=WikipediaQueryRun(
                api_wrapper=WikipediaAPIWrapper(),
                handle_tool_error=True,
            )
        ),
        append_to_state,
    ],
)

writers_room = LoopAgent(
    name="writers_room",
    description="Iterates through research and writing to improve a movie plot outline.",
    sub_agents=[researcher, screenwriter, critic],
    max_iterations=5,
)

file_writer = Agent(
    name="file_writer",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="Creates marketing details and saves a pitch document.",
    instruction="""
    INSTRUCTIONS:
- Create a marketable, contemporary movie title suggestion for the movie described in the PLOT_OUTLINE. If a title has been suggested in PLOT_OUTLINE, you can use it, or replace it with a better one.
- Use your 'write_file' tool to create a new txt file with the following arguments:
  - for a filename, use the movie title
  - Write to the 'movie_pitches' directory.
  - For the 'content' to write, include:
    - The PLOT_OUTLINE
    - The BOX_OFFICE_REPORT
    - The CASTING_REPORT

    PLOT_OUTLINE:
    { PLOT_OUTLINE? }

    BOX_OFFICE_REPORT:
    { box_office_report? }

    CASTING_REPORT:
    { casting_report? }
    """,
    generate_content_config=types.GenerateContentConfig(temperature=0),
    tools=[write_file],
)

film_concept_team = SequentialAgent(
    name="film_concept_team",
    description="Write a film plot outline and save it as a text file.",
    sub_agents=[writers_room, preproduction_team, file_writer],
)

root_agent = Agent(
    name="greeter",
    model=Gemini(model=model_name, retry_options=RETRY_OPTIONS),
    description="Guides the user in crafting a movie plot.",
    instruction="""
- Let the user know you will help them write a pitch for a hit movie. Ask them for   
      a historical figure to create a movie about.
- When they respond, use the 'append_to_state' tool to store the user's response
      in the 'PROMPT' state key and transfer to the 'film_concept_team' agent
    """,
    generate_content_config=types.GenerateContentConfig(temperature=0),
    tools=[append_to_state],
    sub_agents=[film_concept_team],
)

graceful_plugin = Graceful429Plugin(
    name="graceful_429_plugin",
    fallback_text={
        "default": "**[Simulated Response via 429 Graceful Fallback]**\n\nThe API is out of quota. Please retry."
    }
)
graceful_plugin.apply_429_interceptor(root_agent)

app = App(
    name="workflow_agents",
    root_agent=root_agent,
    plugins=[graceful_plugin]
)
PYEOF

echo "=== Setup Complete! ==="
echo "Run Web UI: cd adk_multiagent_systems && adk web --allow_origins \"regex:https://.*\.cloudshell\.dev\" --reload_agents"
EOF
chmod +x run_all.sh

# 3. Updated README.md with yashwantsingh4115
cat << 'EOF' > README.md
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
