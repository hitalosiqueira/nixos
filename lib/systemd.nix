{
  # Baseline strict systemd service sandboxing shared across oneshot timers,
  # backup jobs, and alert scripts. Merge with `// { ... }` for per-unit
  # overrides such as ReadWritePaths, ProtectHome, or PrivateNetwork.
  hardenedServiceConfig = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    ProtectKernelLogs = true;
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    SystemCallArchitectures = "native";
  };
}
