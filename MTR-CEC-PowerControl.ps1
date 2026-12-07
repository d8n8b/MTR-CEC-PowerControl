
# MTR-CEC-PowerControl.ps1
#
# Automatically controls connected displays via HDMI-CEC
# based on Windows Modern Standby events.
#
# Designed for Microsoft Teams Rooms on Windows
# with Pulse-Eight USB-CEC adapters and libCEC.
#
# Event ID 506: Modern Standby entered -> Displays OFF
# Event ID 507: Modern Standby exited  -> Displays ON
#
# All detected CEC adapters receive the same command.


# ============================================================
# CEC ADAPTER DISCOVERY
# ============================================================

function Get-CecPorts {
    # Query libCEC for all available CEC adapters.
    $output = cec-client -l 2>&1
    $ports = @()

    foreach ($line in $output) {
        if ($line -match 'com port:\s*(COM\d+)') {
            $ports += $matches[1]
        }
    }

    # Return unique COM ports.
    return $ports | Sort-Object -Unique
}


# ============================================================
# CEC COMMAND HANDLING
# ============================================================

function Send-Cec($cmd) {
    # Discover available adapters before sending commands.
    $ports = Get-CecPorts

    if ($ports.Count -eq 0) {
        Write-Warning "No CEC adapters found."
        return
    }

    Write-Host "Detected CEC adapters: $($ports -join ', ')"

    # Send the same CEC command to every detected adapter.
    foreach ($port in $ports) {
        try {
            Write-Host "Sending '$cmd' to $port"
            $cmd | cec-client $port -s -d 1 | Out-Null
        }
        catch {
            Write-Warning "Error communicating with $port : $($_.Exception.Message)"
        }
    }
}


# ============================================================
# WINDOWS EVENT CONFIGURATION
# ============================================================

$ids = 506, 507
$provider = 'Microsoft-Windows-Kernel-Power'


# ============================================================
# 1. INITIAL STATE SYNCHRONIZATION
# ============================================================

# Determine the current display state from the most recent
# Modern Standby event recorded in the Windows System log.

$lastEvent = Get-WinEvent -FilterHashtable @{
    LogName      = 'System'
    ProviderName = $provider
    Id           = $ids
} -MaxEvents 1

$lastRecordId = 0

if ($lastEvent) {
    $lastRecordId = $lastEvent.RecordId

    "{0:yyyy-MM-dd HH:mm:ss} | Last Event ID: {1}" -f $lastEvent.TimeCreated, $lastEvent.Id | Write-Host

    if ($lastEvent.Id -eq 507) {
        "Startup sync: Modern Standby exited -> Displays ON" | Write-Host
        Send-Cec "on 0"
    }
    elseif ($lastEvent.Id -eq 506) {
        "Startup sync: Modern Standby entered -> Displays OFF" | Write-Host
        Send-Cec "standby 0"
    }
}
else {
    "No Kernel-Power events 506/507 found. Waiting for new events..." | Write-Host
}


# ============================================================
# 2. CONTINUOUS EVENT MONITORING
# ============================================================

# Check the Windows System log every 5 seconds for new
# Modern Standby events and control all detected displays.

while ($true) {
    try {
        $batch = Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = $provider
            Id           = $ids
        } -MaxEvents 200 |
            Where-Object { $_.RecordId -gt $lastRecordId } |
            Sort-Object RecordId

        foreach ($ev in $batch) {
            ("{0:HH:mm:ss} | Kernel-Power Event ID: {1}" -f $ev.TimeCreated, $ev.Id) | Write-Host

            if ($ev.Id -eq 507) {
                "Modern Standby exited -> Displays ON" | Write-Host
                Send-Cec "on 0"
            }
            elseif ($ev.Id -eq 506) {
                "Modern Standby entered -> Displays OFF" | Write-Host
                Send-Cec "standby 0"
            }

            $lastRecordId = $ev.RecordId
        }

        Start-Sleep -Seconds 5
    }
    catch {
        Write-Warning $_.Exception.Message
        Start-Sleep -Seconds 5
    }
}
