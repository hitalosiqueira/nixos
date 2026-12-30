{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
  systemdLib = import ../lib/systemd.nix;
  cfg = config.services.vaultMedia;
  arrEnabled = cfg.arr.enable;
  sonarrEnabled = arrEnabled && cfg.arr.sonarr.enable;
  radarrEnabled = arrEnabled && cfg.arr.radarr.enable;
  bazarrEnabled = arrEnabled && cfg.arr.bazarr.enable;
  prowlarrEnabled = arrEnabled && cfg.arr.prowlarr.enable;
  qbitEnabled = arrEnabled && cfg.arr.qbittorrent.enable;
  qbitVpn = cfg.arr.qbittorrent.vpn;
  qbitVpnEnabled = qbitEnabled && qbitVpn.enable;
  qbitVpnUseSops = qbitVpnEnabled && qbitVpn.privateKeyFile == null;
  effectiveQbitPrivateKeyFile =
    if qbitVpn.privateKeyFile != null then
      qbitVpn.privateKeyFile
    else
      config.sops.secrets."vpn/wg_private_key".path;
  ytSyncEnabled = cfg.ytSync.enable;
  ytSyncStateDir = "/var/lib/vault-yt-sync";

  declarativePlaylistsFile = pkgs.writeText "vault-yt-sync-declarative.json" (
    builtins.toJSON cfg.ytSync.playlists
  );

  ytSyncScript = pkgs.writeShellApplication {
    name = "vault-yt-sync";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      ffmpeg
      gnused
      jq
      yt-dlp
    ];
    text = ''
      set -euo pipefail

      MEDIA_DIR=${lib.escapeShellArg cfg.mediaDir}
      STATE_DIR=${lib.escapeShellArg ytSyncStateDir}
      DECL_FILE=${lib.escapeShellArg (toString declarativePlaylistsFile)}
      DYN_FILE="$STATE_DIR/playlists.json"
      ARCHIVES_DIR="$STATE_DIR/archives"
      API_KEY_FILE="$STATE_DIR/jellyfin-api-key"
      AUDIO_FMT=${lib.escapeShellArg cfg.ytSync.audioFormat}

      mkdir -p "$ARCHIVES_DIR" "$MEDIA_DIR/library/music" "$MEDIA_DIR/library/clips"

      slugify() {
        printf '%s' "$1" \
          | tr '[:upper:]' '[:lower:]' \
          | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
      }

      sanitize_dirname() {
        printf '%s' "$1" | sed -E 's/[\/\\]+/-/g; s/^[[:space:]]+//; s/[[:space:]]+$//'
      }

      prune_watched_in_dir() {
        local dest="$1"
        local api_key="$2"
        local dest_real deleted=0
        dest_real="$(realpath -m "$dest")"
        [[ -d "$dest_real" ]] || { printf '0\n'; return 0; }

        local users_json user_id items_json item_path real_path
        users_json="$(curl -fsS -H "Authorization: MediaBrowser Token=\"$api_key\"" \
          "http://127.0.0.1:8096/Users" 2>/dev/null || echo '[]')"

        while IFS= read -r user_id; do
          [[ -n "$user_id" ]] || continue
          items_json="$(curl -fsS -H "Authorization: MediaBrowser Token=\"$api_key\"" \
            "http://127.0.0.1:8096/Users/''${user_id}/Items?Recursive=true&Filters=IsPlayed&Fields=Path" \
            2>/dev/null || echo '{"Items":[]}')"
          while IFS= read -r item_path; do
            [[ -n "$item_path" ]] || continue
            real_path="$(realpath -m "$item_path")"
            if [[ "$real_path" == "$dest_real/"* && -f "$real_path" ]]; then
              rm -f -- "$real_path"
              echo "    Pruned watched: $(basename "$real_path")" >&2
              deleted=$(( deleted + 1 ))
            fi
          done < <(printf '%s\n' "$items_json" | jq -r '.Items[]?.Path // empty')
        done < <(printf '%s\n' "$users_json" | jq -r '.[]?.Id // empty')

        printf '%s\n' "$deleted"
      }

      dyn_json='[]'
      if [[ -r "$DYN_FILE" ]]; then
        dyn_json="$(jq -c '.playlists // []' "$DYN_FILE" 2>/dev/null || echo '[]')"
      fi

      merged="$(jq -c -s '
        (.[0] + .[1])
        | unique_by(.name | ascii_downcase)
      ' "$DECL_FILE" <(printf '%s\n' "$dyn_json"))"

      count="$(printf '%s\n' "$merged" | jq 'length')"
      if [[ "$count" -eq 0 ]]; then
        echo "vault-yt-sync: no playlists configured (add via hosts/vault/default.nix or 'media playlist add')."
        exit 0
      fi

      api_key=""
      if [[ -r "$API_KEY_FILE" ]]; then
        api_key="$(tr -d '[:space:]' < "$API_KEY_FILE")"
      fi

      total_new=0
      total_deleted=0
      while IFS=$'\t' read -r name mode max_items order delete_watched url; do
        [[ -n "$name" && -n "$url" ]] || continue
        slug="$(slugify "$name")"
        [[ -n "$slug" ]] || continue
        safe_name="$(sanitize_dirname "$name")"
        archive="$ARCHIVES_DIR/''${slug}.txt"
        touch "$archive"
        before="$(wc -l < "$archive")"

        if [[ "$mode" == "video" ]]; then
          dest="$MEDIA_DIR/library/clips/$safe_name"
        else
          dest="$MEDIA_DIR/library/music/$safe_name"
        fi
        mkdir -p "$dest"

        if [[ "$delete_watched" == "true" ]]; then
          if [[ -n "$api_key" ]]; then
            pruned="$(prune_watched_in_dir "$dest" "$api_key")"
            total_deleted=$(( total_deleted + pruned ))
          else
            echo "    Note: set Jellyfin API key ('media scan set-key <KEY>') to enable auto-delete of watched files."
          fi
        fi

        yt_args=(
          --yes-playlist
          --ignore-errors
          --no-overwrites
          --download-archive "$archive"
        )
        if [[ "$max_items" =~ ^[0-9]+$ && "$max_items" -gt 0 ]]; then
          if [[ "$order" == "oldest-first" ]]; then
            yt_args+=(--playlist-items "-''${max_items}:-1")
          else
            yt_args+=(--playlist-items "1:''${max_items}")
          fi
        fi

        echo "==> Syncing [$mode, max=$max_items, order=$order, prune=$delete_watched] '$name' ($url)"
        if [[ "$mode" == "video" ]]; then
          yt-dlp \
            "''${yt_args[@]}" \
            --format "bv*[vcodec^=avc1]+ba/bv*[vcodec^=vp9]+ba/bv*+ba/b" \
            --merge-output-format mkv \
            --embed-subs \
            --sub-langs "en.*,pt.*" \
            --embed-thumbnail \
            --embed-metadata \
            --output "$dest/%(playlist_index)03d - %(title).100B [%(id)s].%(ext)s" \
            "$url" || true
        else
          yt-dlp \
            "''${yt_args[@]}" \
            --format "ba/b" \
            --extract-audio \
            --audio-format "$AUDIO_FMT" \
            --audio-quality 0 \
            --embed-thumbnail \
            --embed-metadata \
            --parse-metadata "playlist_title:%(album)s" \
            --output "$dest/%(playlist_index)03d - %(title).100B [%(id)s].%(ext)s" \
            "$url" || true
        fi

        after="$(wc -l < "$archive")"
        added=$(( after - before ))
        if [[ "$added" -gt 0 ]]; then
          echo "    Downloaded $added new item(s) into $dest"
          total_new=$(( total_new + added ))
        else
          echo "    Up to date ($after tracked items)."
        fi
      done < <(printf '%s\n' "$merged" | jq -r '.[] | "\(.name)\t\(.mode // "audio")\t\(.maxItems // 5)\t\(.order // "oldest-first")\t\(.deleteWatched // true)\t\(.url)"')

      if [[ ( "$total_new" -gt 0 || "$total_deleted" -gt 0 ) && -n "$api_key" ]]; then
        if curl -fsS -X POST \
          -H "Authorization: MediaBrowser Token=\"$api_key\"" \
          "http://127.0.0.1:8096/Library/Refresh"; then
          echo "==> Triggered Jellyfin library refresh (+$total_new new, -$total_deleted pruned)."
        else
          echo "WARN: failed to trigger Jellyfin library refresh" >&2
        fi
      fi
    '';
  };

  mkTailscaleProxy =
    {
      port,
      upstream,
      frameOptions ? "SAMEORIGIN",
    }:
    {
      "https://${cfg.domain}:${toString port}".extraConfig = ''
        header {
          Strict-Transport-Security "max-age=31536000; includeSubDomains"
          X-Content-Type-Options "nosniff"
          X-Frame-Options "${frameOptions}"
          Referrer-Policy "no-referrer"
          -Server
        }

        reverse_proxy ${upstream}
      '';
    };

  mediaLanHosts = lib.unique [
    cfg.lanDomains.media
    "jellyfin.home"
  ];

  requestsLanHosts = lib.unique [
    cfg.lanDomains.requests
    "seerr.home"
  ];

  lanRewriteEntries =
    map (domain: {
      inherit domain;
      answer = cfg.lanIp;
    }) mediaLanHosts
    ++ lib.optionals cfg.seerr.enable (
      map (domain: {
        inherit domain;
        answer = cfg.lanIp;
      }) requestsLanHosts
    );
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
    ./vpn-netns.nix
  ];

  options.services.vaultMedia = {
    enable = lib.mkEnableOption "self-hosted Jellyfin, Seerr, and *arr home media stack on vault";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of media services.";
    };

    lanIp = lib.mkOption {
      type = lib.types.str;
      default = "192.168.1.141";
      description = "Static home LAN IP of vault used for AdGuard Home local DNS rewrites.";
    };

    lanDomains = {
      media = lib.mkOption {
        type = lib.types.str;
        default = "media.home";
        description = "Primary LAN HTTP hostname routed by Caddy to Jellyfin.";
      };

      requests = lib.mkOption {
        type = lib.types.str;
        default = "requests.home";
        description = "Primary LAN HTTP hostname routed by Caddy to Seerr.";
      };
    };

    openLanAccess = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose Jellyfin (LAN :80, :8096, UDP :7359 discovery) and Seerr (LAN :80) on the home network and register AdGuard Home DNS rewrites.";
    };

    mediaDir = lib.mkOption {
      type = lib.types.str;
      default = "/srv/media";
      description = "Root directory for media libraries and downloads (single filesystem for atomic hardlinks; ready for a dedicated drive mount).";
    };

    hardwareTranscoding = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable AMD Radeon Vega VA-API hardware transcoding for Jellyfin via /dev/dri/renderD128.";
      };

      device = lib.mkOption {
        type = lib.types.str;
        default = "/dev/dri/renderD128";
        description = "DRI render node passed to Jellyfin VA-API.";
      };
    };

    seerr = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Seerr (Jellyfin media request & discovery UI).";
      };

      listenPort = lib.mkOption {
        type = lib.types.port;
        default = 5055;
        description = "Localhost port on which Seerr listens behind Caddy.";
      };
    };

    arr = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Tailscale-only *arr media management services (Sonarr, Radarr, Bazarr, Prowlarr, and optional qBittorrent).";
      };

      sonarr.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Sonarr TV series manager (127.0.0.1:8989).";
      };

      radarr.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Radarr movie manager (127.0.0.1:7878).";
      };

      bazarr.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Bazarr subtitle manager (127.0.0.1:6767).";
      };

      prowlarr.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Prowlarr indexer manager (127.0.0.1:9696).";
      };

      qbittorrent = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable qBittorrent-nox download client (127.0.0.1:8085). Keep disabled until routed through a dedicated VPN tunnel.";
        };

        webuiPort = lib.mkOption {
          type = lib.types.port;
          default = 8085;
          description = "Localhost port for qBittorrent WebUI (defaults to 8085 to avoid clashing with Miniflux on 8080).";
        };

        torrentingPort = lib.mkOption {
          type = lib.types.port;
          default = 6881;
          description = "BitTorrent peer listening port when qBittorrent is enabled.";
        };

        vpn = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Isolate qBittorrent inside a dedicated WireGuard network namespace with fail-closed nftables kill-switch.";
          };

          netnsName = lib.mkOption {
            type = lib.types.str;
            default = "wg-torrent";
            description = "Name of the WireGuard network namespace used to isolate qBittorrent.";
          };

          addresses = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "10.64.0.2/32" ];
            description = "WireGuard tunnel CIDR address(es) assigned inside the qBittorrent netns.";
          };

          dns = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ "10.64.0.1" ];
            description = "VPN DNS server(s) bind-mounted as /etc/resolv.conf inside the qBittorrent netns.";
          };

          disableIPv6 = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Disable IPv6 inside the qBittorrent netns to prevent IPv6 leaks.";
          };

          sopsFile = lib.mkOption {
            type = lib.types.path;
            default = ../secrets/vault.yaml;
            description = "Path to the sops-encrypted YAML file containing vpn/wg_private_key.";
          };

          privateKeyFile = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional override path to the WireGuard private key file; defaults to sops-nix secret vpn/wg_private_key.";
          };

          presharedKeyFile = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional path to a WireGuard preshared key file.";
          };

          forwardedPort = lib.mkOption {
            type = lib.types.nullOr lib.types.port;
            default = null;
            description = "Optional VPN-forwarded TCP/UDP BitTorrent port allowed inbound on wg0 inside the netns.";
          };

          peer = {
            publicKey = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "WireGuard VPN server peer public key.";
            };

            endpoint = lib.mkOption {
              type = lib.types.str;
              default = "";
              example = "198.51.100.10:51820";
              description = "WireGuard VPN server host:port endpoint.";
            };

            allowedIPs = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "0.0.0.0/0" ];
              description = "WireGuard AllowedIPs routed through the VPN peer.";
            };

            persistentKeepalive = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 25;
              description = "WireGuard PersistentKeepalive interval in seconds.";
            };
          };
        };
      };
    };

    ports = {
      jellyfin = lib.mkOption {
        type = lib.types.port;
        default = 8449;
        description = "Tailscale-only HTTPS port exposed by Caddy for Jellyfin.";
      };

      seerr = lib.mkOption {
        type = lib.types.port;
        default = 8450;
        description = "Tailscale-only HTTPS port exposed by Caddy for Seerr.";
      };

      sonarr = lib.mkOption {
        type = lib.types.port;
        default = 8451;
        description = "Tailscale-only HTTPS port exposed by Caddy for Sonarr.";
      };

      radarr = lib.mkOption {
        type = lib.types.port;
        default = 8452;
        description = "Tailscale-only HTTPS port exposed by Caddy for Radarr.";
      };

      bazarr = lib.mkOption {
        type = lib.types.port;
        default = 8453;
        description = "Tailscale-only HTTPS port exposed by Caddy for Bazarr.";
      };

      prowlarr = lib.mkOption {
        type = lib.types.port;
        default = 8454;
        description = "Tailscale-only HTTPS port exposed by Caddy for Prowlarr.";
      };

      qbittorrent = lib.mkOption {
        type = lib.types.port;
        default = 8455;
        description = "Tailscale-only HTTPS port exposed by Caddy for qBittorrent WebUI.";
      };
    };

    ytSync = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable periodic yt-dlp YouTube playlist sync (audio Music and/or video Clips) into Jellyfin libraries.";
      };

      calendar = lib.mkOption {
        type = lib.types.str;
        default = "0/2:00:00";
        description = "Systemd OnCalendar schedule for checking tracked YouTube playlists.";
      };

      audioFormat = lib.mkOption {
        type = lib.types.str;
        default = "m4a";
        description = "Audio container/codec for audio-mode YouTube playlists (m4a provides universal Direct Play on Android TV/mobile/web).";
      };

      playlists = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption {
                type = lib.types.str;
                description = "Display name / folder name for the playlist under music/ or clips/.";
              };
              url = lib.mkOption {
                type = lib.types.str;
                description = "Public or unlisted YouTube playlist URL.";
              };
              mode = lib.mkOption {
                type = lib.types.enum [
                  "audio"
                  "video"
                ];
                default = "audio";
                description = "Download mode: 'audio' (Music library with cover art & album tags) or 'video' (Clips library MKV).";
              };
              maxItems = lib.mkOption {
                type = lib.types.ints.unsigned;
                default = 5;
                description = "Maximum number of most recent playlist items to check/download (0 = unlimited).";
              };
              order = lib.mkOption {
                type = lib.types.enum [
                  "oldest-first"
                  "newest-first"
                ];
                default = "oldest-first";
                description = "Playlist order on YouTube ('oldest-first' reverses to grab the latest added at the bottom; 'newest-first' grabs from the top).";
              };
              deleteWatched = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Delete downloaded files once marked Played in Jellyfin (archive ID is kept so they are never re-downloaded).";
              };
            };
          }
        );
        default = [ ];
        description = "Declarative YouTube playlists synced alongside CLI-managed playlists in /var/lib/vault-yt-sync/playlists.json.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    # Shared media group for atomic hardlinks across Jellyfin, *arr, qBittorrent, and SSH rsync uploads.
    users.groups.media = { };
    users.users.${identity.username}.extraGroups = [
      "media"
    ]
    ++ lib.optional config.services.syncthing.enable "syncthing";
    users.users.jellyfin.extraGroups = [
      "render"
      "video"
    ]
    ++ lib.optional config.services.syncthing.enable "syncthing";

    # AMD Radeon Vega VA-API support for Jellyfin hardware transcoding.
    hardware.graphics = lib.mkIf cfg.hardwareTranscoding.enable {
      enable = true;
      extraPackages = with pkgs; [
        libva-vdpau-driver
      ];
    };

    environment.systemPackages =
      lib.optionals cfg.hardwareTranscoding.enable [
        pkgs.libva-utils
      ]
      ++ lib.optionals ytSyncEnabled [
        ytSyncScript
        pkgs.jq
      ];

    # TRaSH Guides shared media layout (SGID 2775 root:media) + IPTV symlink to Syncthing.
    systemd.tmpfiles.rules = [
      "d ${cfg.mediaDir} 2775 root media -"
      "d ${cfg.mediaDir}/library 2775 root media -"
      "d ${cfg.mediaDir}/library/movies 2775 root media -"
      "d ${cfg.mediaDir}/library/tv 2775 root media -"
      "d ${cfg.mediaDir}/library/music 2775 root media -"
      "d ${cfg.mediaDir}/library/clips 2775 root media -"
      "d ${cfg.mediaDir}/library/home-videos 2775 root media -"
      "d ${cfg.mediaDir}/downloads 2775 root media -"
      "d ${cfg.mediaDir}/downloads/incomplete 2775 root media -"
      "d ${cfg.mediaDir}/downloads/complete 2775 root media -"
      "d ${cfg.mediaDir}/downloads/complete/movies 2775 root media -"
      "d ${cfg.mediaDir}/downloads/complete/tv 2775 root media -"
      "d ${cfg.mediaDir}/downloads/complete/manual 2775 root media -"
    ]
    ++ lib.optionals ytSyncEnabled [
      "d ${ytSyncStateDir} 2775 root media -"
      "d ${ytSyncStateDir}/archives 2775 root media -"
      "f ${ytSyncStateDir}/playlists.json 0664 root media - {\"playlists\":[]}"
    ]
    ++ lib.optional config.services.syncthing.enable "L+ ${cfg.mediaDir}/iptv - - - - ${config.services.syncthing.dataDir}/iptv";

    services.jellyfin = {
      enable = true;
      group = "media";
      openFirewall = false;
      hardwareAcceleration = lib.mkIf cfg.hardwareTranscoding.enable {
        enable = true;
        inherit (cfg.hardwareTranscoding) device;
        type = "vaapi";
      };
      forceEncodingConfig = cfg.hardwareTranscoding.enable;
      transcoding = lib.mkIf cfg.hardwareTranscoding.enable {
        enableHardwareEncoding = true;
        enableToneMapping = false;
        throttleTranscoding = true;
        deleteSegments = true;
        hardwareDecodingCodecs = {
          h264 = true;
          hevc = true;
          hevc10bit = true;
          vp9 = true;
        };
        hardwareEncodingCodecs = {
          hevc = true;
          av1 = false;
        };
      };
    };

    # Disable PrivateUsers on jellyfin so supplementary groups (render, video, syncthing) resolve properly.
    systemd.services.jellyfin.serviceConfig.PrivateUsers = lib.mkForce false;

    services.seerr = lib.mkIf cfg.seerr.enable {
      enable = true;
      port = cfg.seerr.listenPort;
      stateRevision = 1;
      openFirewall = false;
    };

    systemd.services.seerr = lib.mkIf cfg.seerr.enable {
      environment.HOST = "127.0.0.1";
    };

    services.sonarr = lib.mkIf sonarrEnabled {
      enable = true;
      group = "media";
      openFirewall = false;
      settings.server = {
        bindaddress = "127.0.0.1";
        port = 8989;
      };
    };

    systemd.services.sonarr = lib.mkIf sonarrEnabled {
      serviceConfig.UMask = lib.mkForce "0002";
    };

    services.radarr = lib.mkIf radarrEnabled {
      enable = true;
      group = "media";
      openFirewall = false;
      settings.server = {
        bindaddress = "127.0.0.1";
        port = 7878;
      };
    };

    systemd.services.radarr = lib.mkIf radarrEnabled {
      serviceConfig.UMask = lib.mkForce "0002";
    };

    services.bazarr = lib.mkIf bazarrEnabled {
      enable = true;
      group = "media";
      openFirewall = false;
      settings.general = {
        ip = "127.0.0.1";
        port = 6767;
      };
    };

    systemd.services.bazarr = lib.mkIf bazarrEnabled {
      serviceConfig.UMask = lib.mkForce "0002";
    };

    services.prowlarr = lib.mkIf prowlarrEnabled {
      enable = true;
      openFirewall = false;
      settings.server = {
        bindaddress = "127.0.0.1";
        port = 9696;
      };
    };

    sops = lib.mkIf qbitVpnUseSops {
      defaultSopsFile = lib.mkDefault qbitVpn.sopsFile;
      age.sshKeyPaths = lib.mkDefault [ "/etc/ssh/ssh_host_ed25519_key" ];

      secrets."vpn/wg_private_key".mode = "0400";
    };

    services.vpnNetns.${qbitVpn.netnsName} = lib.mkIf qbitVpnEnabled {
      enable = true;
      inherit (qbitVpn)
        addresses
        dns
        disableIPv6
        presharedKeyFile
        peer
        ;
      privateKeyFile = effectiveQbitPrivateKeyFile;
      inboundPorts = lib.optionalAttrs (qbitVpn.forwardedPort != null) {
        tcp = [ qbitVpn.forwardedPort ];
        udp = [ qbitVpn.forwardedPort ];
      };
      portForwards = [
        {
          hostAddress = "127.0.0.1";
          hostPort = cfg.arr.qbittorrent.webuiPort;
          targetPort = cfg.arr.qbittorrent.webuiPort;
        }
      ];
    };

    services.qbittorrent = lib.mkIf qbitEnabled {
      enable = true;
      group = "media";
      openFirewall = false;
      inherit (cfg.arr.qbittorrent) webuiPort;
      torrentingPort =
        if qbitVpnEnabled && qbitVpn.forwardedPort != null then
          qbitVpn.forwardedPort
        else
          cfg.arr.qbittorrent.torrentingPort;
      serverConfig = {
        LegalNotice.Accepted = true;
        BitTorrent.Session = {
          DefaultSavePath = "${cfg.mediaDir}/downloads/complete";
          TempPath = "${cfg.mediaDir}/downloads/incomplete";
          TempPathEnabled = true;
          MaxActiveDownloads = 3;
          MaxActiveTorrents = 6;
        }
        // lib.optionalAttrs qbitVpnEnabled {
          Interface = "wg0";
          InterfaceName = "wg0";
        };
        Preferences.WebUI = {
          Address = "127.0.0.1";
          HostHeaderValidation = false;
          CSRFProtection = false;
        };
      };
    };

    systemd.services.qbittorrent = lib.mkIf qbitEnabled (
      {
        serviceConfig.UMask = lib.mkForce "0002";
      }
      // lib.optionalAttrs qbitVpnEnabled {
        bindsTo = [ "vpn-netns-${qbitVpn.netnsName}.service" ];
        after = [ "vpn-netns-${qbitVpn.netnsName}.service" ];
        serviceConfig = {
          UMask = lib.mkForce "0002";
          NetworkNamespacePath = "/var/run/netns/${qbitVpn.netnsName}";
          BindReadOnlyPaths = [ "/etc/netns/${qbitVpn.netnsName}/resolv.conf:/etc/resolv.conf" ];
        };
      }
    );

    environment.etc."vault-yt-sync/declarative.json" = lib.mkIf ytSyncEnabled {
      source = declarativePlaylistsFile;
    };

    systemd.services.vault-yt-sync = lib.mkIf ytSyncEnabled {
      description = "Sync tracked YouTube playlists into Jellyfin media libraries";
      restartIfChanged = false;
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = systemdLib.hardenedServiceConfig // {
        Type = "oneshot";
        Group = "media";
        UMask = "0002";
        Nice = 19;
        IOSchedulingClass = "idle";
        MemoryDenyWriteExecute = false;
        ExecStart = lib.getExe ytSyncScript;
        ReadWritePaths = [
          "${cfg.mediaDir}/library"
          ytSyncStateDir
        ];
      };
    };

    systemd.timers.vault-yt-sync = lib.mkIf ytSyncEnabled {
      description = "Periodic YouTube playlist sync timer";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.ytSync.calendar;
        RandomizedDelaySec = "10m";
        Persistent = true;
      };
    };

    # Register local LAN DNS rewrites (media.home, requests.home) when AdGuard Home is enabled.
    services.vaultAdguard.rewrites = lib.mkIf (
      cfg.openLanAccess && config.services.vaultAdguard.enable
    ) lanRewriteEntries;

    services.caddy = {
      enable = true;
      virtualHosts = lib.mkMerge [
        (mkTailscaleProxy {
          port = cfg.ports.jellyfin;
          upstream = "127.0.0.1:8096";
        })
        (lib.mkIf cfg.seerr.enable (mkTailscaleProxy {
          port = cfg.ports.seerr;
          upstream = "127.0.0.1:${toString cfg.seerr.listenPort}";
        }))
        (lib.mkIf sonarrEnabled (mkTailscaleProxy {
          port = cfg.ports.sonarr;
          upstream = "127.0.0.1:8989";
        }))
        (lib.mkIf radarrEnabled (mkTailscaleProxy {
          port = cfg.ports.radarr;
          upstream = "127.0.0.1:7878";
        }))
        (lib.mkIf bazarrEnabled (mkTailscaleProxy {
          port = cfg.ports.bazarr;
          upstream = "127.0.0.1:6767";
        }))
        (lib.mkIf prowlarrEnabled (mkTailscaleProxy {
          port = cfg.ports.prowlarr;
          upstream = "127.0.0.1:9696";
        }))
        (lib.mkIf qbitEnabled (mkTailscaleProxy {
          port = cfg.ports.qbittorrent;
          upstream = "127.0.0.1:${toString cfg.arr.qbittorrent.webuiPort}";
        }))
        (lib.mkIf cfg.openLanAccess {
          "${lib.concatMapStringsSep ", " (h: "http://${h}") mediaLanHosts}".extraConfig = ''
            header {
              X-Content-Type-Options "nosniff"
              Referrer-Policy "no-referrer"
              -Server
            }

            reverse_proxy 127.0.0.1:8096
          '';
        })
        (lib.mkIf (cfg.openLanAccess && cfg.seerr.enable) {
          "${lib.concatMapStringsSep ", " (h: "http://${h}") requestsLanHosts}".extraConfig = ''
            header {
              X-Content-Type-Options "nosniff"
              X-Frame-Options "SAMEORIGIN"
              Referrer-Policy "no-referrer"
              -Server
            }

            reverse_proxy 127.0.0.1:${toString cfg.seerr.listenPort}
          '';
        })
      ];
    };

    networking.firewall = {
      allowedTCPPorts = lib.optionals cfg.openLanAccess [
        80
        8096
      ];
      allowedUDPPorts = lib.optionals cfg.openLanAccess [
        7359
      ];
      interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
        cfg.ports.jellyfin
      ]
      ++ lib.optional cfg.seerr.enable cfg.ports.seerr
      ++ lib.optional sonarrEnabled cfg.ports.sonarr
      ++ lib.optional radarrEnabled cfg.ports.radarr
      ++ lib.optional bazarrEnabled cfg.ports.bazarr
      ++ lib.optional prowlarrEnabled cfg.ports.prowlarr
      ++ lib.optional qbitEnabled cfg.ports.qbittorrent;
    };
  };
}
