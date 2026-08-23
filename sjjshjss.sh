#!/bin/bash
# ======================================================================
# ARP Scout - Active ARP Scanner (Pure Text UI)
# Version: 1.0
# Inspired by netdiscover, but with a different interface.
# Scans local subnet via ARP requests to discover live hosts.
# Requires root privileges.
# ======================================================================

# ---------- Root check ----------
if [[ $EUID -ne 0 ]]; then
    echo "Error: This tool must be run as root."
    echo "Please use: sudo bash arp-scout.sh"
    exit 1
fi

# ---------- Check dependencies ----------
if ! command -v arping &>/dev/null; then
    echo "Error: 'arping' not found. Installing..."
    sudo apt update && sudo apt install iputils-arping -y
fi

if ! command -v ip &>/dev/null; then
    echo "Error: 'ip' not found. Please install iproute2."
    exit 1
fi

# ---------- Global variables ----------
INTERFACE=""
SUBNET=""
RESULTS=()
TEMP_FILE="/tmp/arp_scout_results.txt"
SCAN_RUNNING=0

# ---------- Functions ----------

# Get available interfaces (excluding lo)
get_interfaces() {
    ip -o link show | awk -F': ' '{print $2}' | grep -v lo
}

# Get subnet from interface (assumes /24)
get_subnet_from_interface() {
    local iface="$1"
    local ip_cidr=$(ip -o -f inet addr show "$iface" | awk '{print $4}')
    if [[ -n "$ip_cidr" ]]; then
        echo "$ip_cidr"
    else
        echo ""
    fi
}

# ---------- Show ASCII banner ----------
show_banner() {
    clear
    cat << "EOF"
╔═══════════════════════════════════════════════════════════════════╗
║                                                                   ║
║    █████╗ ██████╗ ██████╗     ███████╗ ██████╗ ██████╗ ██╗   ██╗║
║   ██╔══██╗██╔══██╗██╔══██╗    ██╔════╝██╔═══██╗██╔══██╗╚██╗ ██╔╝║
║   ███████║██████╔╝██║  ██║    ███████╗██║   ██║██████╔╝ ╚████╔╝ ║
║   ██╔══██║██╔══██╗██║  ██║    ╚════██║██║   ██║██╔══██╗  ╚██╔╝  ║
║   ██║  ██║██║  ██║██████╔╝    ███████║╚██████╔╝██║  ██║   ██║   ║
║   ╚═╝  ╚═╝╚═╝  ╚═╝╚═════╝     ╚══════╝ ╚═════╝ ╚═╝  ╚═╝   ╚═╝   ║
║                                                                   ║
║            ARP Scout - Active Network Scanner v1.0                ║
║                                                                   ║
║   Description:                                                    ║
║     Actively scans a local subnet using ARP requests to          ║
║     discover live hosts and their MAC addresses.                  ║
║     Inspired by netdiscover, but with a different interface.      ║
║                                                                   ║
║   Features:                                                       ║
║     - ARP-based host discovery (fast and reliable)                ║
║     - Automatic interface and subnet detection                    ║
║     - Progress bar during scan                                    ║
║     - View and save results to file                               ║
║                                                                   ║
║   Usage:                                                          ║
║     sudo bash arp-scout.sh                                        ║
║     (Interactive text menu guides you through all options)        ║
║                                                                   ║
║   Legal Warning:                                                  ║
║     This tool is for authorized security testing and research     ║
║     ONLY. Unauthorized scanning of networks/systems is illegal    ║
║     and violates the Computer Fraud and Abuse Act and similar     ║
║     laws worldwide. Use at your own risk.                        ║
║                                                                   ║
╚═══════════════════════════════════════════════════════════════════╝
EOF
    echo ""
    echo "Press Enter to continue..."
    read -r
}

# ---------- Main menu ----------
main_menu() {
    while true; do
        clear
        echo "=========================================="
        echo "  ARP Scout - Main Menu"
        echo "=========================================="
        echo ""
        echo "  Interface: ${INTERFACE:-Not set}"
        echo "  Subnet:    ${SUBNET:-Not set}"
        echo "  Hosts found: ${#RESULTS[@]}"
        echo ""
        echo "  1. Select Interface"
        echo "  2. Set Subnet (manually)"
        echo "  3. Start ARP Scan"
        echo "  4. View Results"
        echo "  5. Save Results to File"
        echo "  6. Exit"
        echo ""
        read -p "Choose an option [1-6]: " choice

        case $choice in
            1)
                select_interface
                ;;
            2)
                set_subnet
                ;;
            3)
                start_scan
                ;;
            4)
                view_results
                ;;
            5)
                save_results
                ;;
            6)
                echo "Goodbye!"
                exit 0
                ;;
            *)
                echo "Invalid option. Press Enter to continue..."
                read -r
                ;;
        esac
    done
}

# ---------- Select interface ----------
select_interface() {
    clear
    echo "Available network interfaces:"
    ifaces=$(get_interfaces)
    if [[ -z "$ifaces" ]]; then
        echo "No interfaces found."
        read -p "Press Enter to continue..."
        return
    fi
    # Display numbered list
    i=1
    declare -a iface_array
    for iface in $ifaces; do
        echo "  $i) $iface"
        iface_array[$i]=$iface
        ((i++))
    done
    read -p "Select interface number: " num
    if [[ $num -ge 1 && $num -lt $i ]]; then
        INTERFACE="${iface_array[$num]}"
        # Auto-detect subnet
        subnet=$(get_subnet_from_interface "$INTERFACE")
        if [[ -n "$subnet" ]]; then
            SUBNET="$subnet"
            echo "Interface set to $INTERFACE. Subnet auto-detected: $SUBNET"
        else
            echo "Interface set to $INTERFACE. No IP assigned? Please set subnet manually."
        fi
    else
        echo "Invalid selection."
    fi
    read -p "Press Enter to continue..."
}

# ---------- Set subnet manually ----------
set_subnet() {
    clear
    echo "Current subnet: ${SUBNET:-Not set}"
    read -p "Enter new subnet (e.g., 192.168.1.0/24): " new_subnet
    if [[ -n "$new_subnet" ]]; then
        SUBNET="$new_subnet"
        echo "Subnet updated to $SUBNET"
    else
        echo "No change."
    fi
    read -p "Press Enter to continue..."
}

# ---------- Scan function ----------
start_scan() {
    if [[ -z "$INTERFACE" || -z "$SUBNET" ]]; then
        echo "Error: Interface or Subnet not set. Please configure first."
        read -p "Press Enter to continue..."
        return
    fi

    # Extract base IP (e.g., 192.168.1)
    base_ip=$(echo "$SUBNET" | cut -d'.' -f1-3)
    if [[ -z "$base_ip" ]]; then
        echo "Error: Invalid subnet format. Use like 192.168.1.0/24"
        read -p "Press Enter to continue..."
        return
    fi

    echo "Starting scan on $SUBNET via $INTERFACE ..."
    echo "Scanning ${base_ip}.1 to ${base_ip}.254"
    echo ""

    RESULTS=()
    > "$TEMP_FILE"
    local total=254
    local found=0

    for i in {1..254}; do
        target="${base_ip}.${i}"
        # Show progress on same line
        percent=$((i * 100 / total))
        echo -ne "Progress: $percent% ($i/$total) | Found: $found hosts\r"

        output=$(arping -c 1 -w 1 -I "$INTERFACE" "$target" 2>&1)
        if echo "$output" | grep -q "1 received"; then
            mac=$(echo "$output" | grep -oE '([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}')
            if [[ -n "$mac" ]]; then
                echo "$target|$mac" >> "$TEMP_FILE"
                ((found++))
            fi
        fi
    done

    echo "" # newline after progress
    # Read results
    if [[ -s "$TEMP_FILE" ]]; then
        while IFS= read -r line; do
            RESULTS+=("$line")
        done < "$TEMP_FILE"
    fi

    echo ""
    echo "Scan completed. Found ${#RESULTS[@]} active host(s)."
    read -p "Press Enter to continue..."
}

# ---------- View results ----------
view_results() {
    if [[ ${#RESULTS[@]} -eq 0 ]]; then
        echo "No results yet. Run a scan first."
        read -p "Press Enter to continue..."
        return
    fi
    clear
    echo "=========================================="
    echo "  Active Hosts on $SUBNET"
    echo "=========================================="
    printf "%-20s %-20s\n" "IP Address" "MAC Address"
    echo "------------------------------------------"
    for entry in "${RESULTS[@]}"; do
        ip=$(echo "$entry" | cut -d'|' -f1)
        mac=$(echo "$entry" | cut -d'|' -f2)
        printf "%-20s %-20s\n" "$ip" "$mac"
    done
    echo ""
    read -p "Press Enter to continue..."
}

# ---------- Save results ----------
save_results() {
    if [[ ${#RESULTS[@]} -eq 0 ]]; then
        echo "No results to save."
        read -p "Press Enter to continue..."
        return
    fi
    read -p "Enter filename (e.g., scan.txt): " filename
    if [[ -z "$filename" ]]; then
        filename="arp_scan_results.txt"
    fi
    {
        echo "ARP Scout Scan Results"
        echo "-----------------------"
        echo "Interface: $INTERFACE"
        echo "Subnet: $SUBNET"
        echo "Date: $(date)"
        echo ""
        printf "%-20s %-20s\n" "IP Address" "MAC Address"
        for entry in "${RESULTS[@]}"; do
            ip=$(echo "$entry" | cut -d'|' -f1)
            mac=$(echo "$entry" | cut -d'|' -f2)
            printf "%-20s %-20s\n" "$ip" "$mac"
        done
    } > "$filename"
    echo "Results saved to $filename"
    read -p "Press Enter to continue..."
}

# ---------- Main ----------
show_banner
main_menu