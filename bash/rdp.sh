#!/bin/bash

# This script allows you to quickly connect to GCP VMs via RoyalTSX

# Exit on error, undefined vars, pipe failures
set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# File paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECTS_FILE="$SCRIPT_DIR/projects.txt"

# Ensure projects file exists
touch "$PROJECTS_FILE"

# Check for python3
if ! command -v python3 &> /dev/null; then
    echo -e "${RED}Error: python3 is required but not found.${NC}"
    exit 1
fi

# Function to check gcloud auth
check_auth() {
    set +e
    echo -e "${YELLOW}Checking gcloud authentication...${NC}"
    auth_status=$(gcloud auth describe stdavis@utah.gov 2>&1)

    echo "$auth_status" | grep -q "gcloud.auth.describe"
    if [ $? -eq 0 ]; then
        echo -e "${RED}Not authenticated. Starting login flow...${NC}"
        gcloud auth login
    else
        echo -e "${GREEN}Authenticated.${NC}"
    fi
    set -e
}

# Function to find an available port
find_free_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("", 0)); print(s.getsockname()[1]); s.close()'
}

# Function to select a project
select_project() {
    while true; do
        local projects=()
        local i=1
        while IFS= read -r line || [[ -n "$line" ]]; do
            if [[ -n "$line" ]]; then
                projects+=("$line")
                ((i++))
            fi
        done < "$PROJECTS_FILE"

        local choice=""
        if [[ -n "${1:-}" ]]; then
            choice="$1"
            shift # Remove the argument so it's not used again in the loop
        else
            echo -e "\n${YELLOW}Select a GCP Project:${NC}"
            for ((j=0; j<${#projects[@]}; j++)); do
                echo "$((j+1))) ${projects[$j]}"
            done
            echo "a) [Add new project]"
            read -p "Choice: " choice
        fi

        if [[ "$choice" == "a" ]]; then
            read -p "Enter new project ID: " new_project
            if [[ -n "$new_project" ]]; then
                echo "$new_project" >> "$PROJECTS_FILE"
                echo -e "${GREEN}Project added.${NC}"
                PROJECT_ID="$new_project"
                break
            fi
        elif [[ "$choice" =~ ^[0-9]+$ ]] && [[ "$choice" -gt 0 && "$choice" -lt "$i" ]]; then
            PROJECT_ID="${projects[$((choice-1))]}"
            break
        else
            echo -e "${RED}Invalid choice: $choice${NC}"
            # If it was a CLI arg, we should probably exit or fall back to interactive
            if [[ -n "${choice:-}" ]]; then
                set -- # Clear positional parameters to force interactive mode
            fi
        fi
    done
}

# Function to select a VM
select_vm() {
    echo -e "${YELLOW}Fetching instances for project $PROJECT_ID...${NC}"
    local instances
    if ! instances=$(gcloud compute instances list --project="$PROJECT_ID" --format="value(name,zone,status)" 2>&1); then
        echo -e "${RED}Error fetching instances:${NC}"
        echo "$instances"
        return 1
    fi

    if [[ -z "$instances" ]]; then
        echo -e "${RED}No instances found in project $PROJECT_ID.${NC}"
        return 1
    fi

    local count
    count=$(echo "$instances" | wc -l | xargs)

    if [[ "$count" -eq 1 ]]; then
        VM_NAME=$(echo "$instances" | awk '{print $1}')
        VM_ZONE=$(echo "$instances" | awk '{print $2}')
        VM_STATUS=$(echo "$instances" | awk '{print $3}')
        echo -e "${GREEN}Only one VM found: $VM_NAME. Selecting it.${NC}"
    else
        echo -e "\n${YELLOW}Select a VM:${NC}"
        local i=1
        local vm_list=()
        while IFS= read -r line; do
            vm_list+=("$line")
            local name=$(echo "$line" | awk '{print $1}')
            local status=$(echo "$line" | awk '{print $3}')
            echo "$i) $name ($status)"
            ((i++))
        done <<< "$instances"

        read -p "Choice: " choice
        if [[ "$choice" -gt 0 && "$choice" -lt "$i" ]]; then
            local selected="${vm_list[$((choice-1))]}"
            VM_NAME=$(echo "$selected" | awk '{print $1}')
            VM_ZONE=$(echo "$selected" | awk '{print $2}')
            VM_STATUS=$(echo "$selected" | awk '{print $3}')
        else
            echo -e "${RED}Invalid choice.${NC}"
            return 1
        fi
    fi
}

# Function to start VM if stopped
ensure_vm_running() {
    if [[ "$VM_STATUS" != "RUNNING" ]]; then
        echo -e "${YELLOW}VM $VM_NAME is $VM_STATUS. Starting it...${NC}"
        gcloud compute instances start "$VM_NAME" --zone="$VM_ZONE" --project="$PROJECT_ID"
        echo -e "${GREEN}VM started.${NC}"
    fi
}

# Main execution
check_auth

while true; do
    if select_project "${@:-}"; then
        set -- # Clear arguments after first use
        if select_vm; then
            ensure_vm_running

            LOCAL_PORT=$(find_free_port)
            echo -e "${YELLOW}Starting IAP tunnel on localhost:$LOCAL_PORT...${NC}"

            # Start tunnel in background
            gcloud compute start-iap-tunnel "$VM_NAME" 3389 \
                --local-host-port="localhost:$LOCAL_PORT" \
                --zone="$VM_ZONE" \
                --project="$PROJECT_ID" &
            TUNNEL_PID=$!

            # Cleanup on exit
            cleanup() {
                echo -e "\n${YELLOW}Stopping tunnel (PID: $TUNNEL_PID)...${NC}"
                kill "$TUNNEL_PID" 2>/dev/null || true
                exit 0
            }
            trap cleanup SIGINT SIGTERM

            echo -e "${YELLOW}Waiting for tunnel to establish...${NC}"
            sleep 3

            echo -e "${GREEN}Launching Royal TSX...${NC}"
            # Use the rtsx:// scheme with URL-encoded rdp:// prefix as per documentation
            # rdp:// encoded is rdp%3A%2F%2F
            if ! open "rtsx://rdp%3A%2F%2F127.0.0.1:$LOCAL_PORT" 2>/dev/null; then
                echo -e "${RED}Error: Could not launch Royal TSX via rtsx:// scheme.${NC}"
                echo -e "${YELLOW}Trying fallback to rdp:// scheme...${NC}"
                if ! open "rdp://127.0.0.1:$LOCAL_PORT" 2>/dev/null; then
                    echo -e "${RED}Failed to launch Royal TSX. Please ensure it is installed.${NC}"
                fi
            fi

            echo -e "${GREEN}Tunnel active. Press Ctrl+C to stop and exit.${NC}"
            wait "$TUNNEL_PID"
        fi
    fi
done
