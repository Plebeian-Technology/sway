---
lat:
  mode: how-to
---
# Route legislation requests through Tailscale

Use the optional [[config/deploy.yml|Kamal accessory]] to verify that [[pipeline-request-traffic#Private HTTP proxy|legislation requests]] leave through a different public address. The Pi and Cloudflare Tunnel retain their existing routes.

1. Choose a trusted remote exit node or enable the [Mullvad add-on](https://tailscale.com/docs/features/exit-nodes/mullvad-exit-nodes) for the accessory. Keep the Kamal network limited to trusted containers. The listener has no authentication or published host port.
2. Before enabling the proxy, check every exit eligible for automatic selection. Set `SWAY_MULLVAD_EXIT_NODE=auto:any` in `deploy/config/sway.env` only if every eligible exit is trusted and outside the home network. If any eligible exit is on the home network or you cannot verify all of them, pin a trusted remote exit by setting `SWAY_MULLVAD_EXIT_NODE` to its Tailscale IPv4 address from `tailscale exit-node list` before enabling the proxy. Tailscale CLI checks cannot bind in-flight packets to the exit they verified during automatic changes. A blank setting disables the proxy. See [[deploy/config/sway.env.example]] and [Tailscale's automatic exit node documentation](https://tailscale.com/docs/features/exit-nodes/auto-exit-nodes).
3. Run `./scripts/deploy.sh --skip-file-upload` from the repository root. The deploy checks the [[deploy-configuration#Legislation proxy image|proxy image]], publishes it if missing and starts the accessory. Omit the flag to sync map and seed files too. Source downloads stay blocked until the accessory joins the tailnet.
4. If the app already deployed and only the proxy needs recovery, run `ruby scripts/deploy/image_builder.rb` followed by `ruby -r ./lib/sway/deploy/legislation_proxy_image -e 'exit Sway::Deploy::LegislationProxyImage.run(no_build: false)'`. After publication succeeds, run `kamal accessory boot legislation_proxy` for an absent container or `kamal accessory reboot legislation_proxy` for an existing one.
5. On the Pi, run `docker exec -it sway-egress tailscale up --hostname=sway-egress --shields-up` for a new identity. Follow the sign-in link. Grant Mullvad access if desired. Keep the `sway-egress-state` volume private. It holds the device identity across restarts.
6. Run `docker exec sway-egress tailscale status` and confirm an online exit. Compare `curl -4 -fsS https://api.ipify.org` on the Pi with `docker run --rm --network kamal curlimages/curl --fail --max-time 15 --proxy http://sway-egress:8080 https://api.ipify.org`. Repeat with `curl -6` and `https://api6.ipify.org` for IPv6. An unavailable address family must fail through the proxy. Check `docker logs --tail 30 sway-egress` if requests fail.
7. Open **Admin → Data → Legislation Proxy** at `/admin/legislation_proxy`. Check the exit ID and the last verified outbound addresses. Compare the tunnel counts before and after a pipeline run. The page refreshes every 30 seconds while active. Counts include all clients and reset on accessory restart. If status is unavailable after upgrading, confirm that the accessory rebooted with the new guard.
8. Repeat the connection check after an exit change. Ordinary deployments reuse the identity in the named volume.

## Change or disable the proxy

Schedule changes between pipeline runs. Disabling the proxy restores ordinary routing and can expose the host's public IP to providers.

1. To change servers or switch modes, apply the exit selection criteria in step 2 before updating the setting. Run `kamal accessory reboot legislation_proxy` and repeat the connection check.
2. To disable the proxy, clear the setting and run [[scripts/deploy.sh]]. Verify both application roles have rolled over before stopping the old accessory with `docker stop sway-egress` on the Pi.
3. To retire the identity, remove the device in the Tailscale admin console and release any Mullvad slot.
