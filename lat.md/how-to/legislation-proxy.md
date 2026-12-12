---
lat:
  mode: how-to
---
# Route legislation requests through Mullvad

Use the optional [[config/deploy.yml|Kamal accessory]] to send [[pipeline-request-traffic#Pipeline request traffic|legislation requests]] through a separate Tailscale identity. The Pi and Cloudflare Tunnel keep their existing routes.

1. On a Tailscale device with the [Mullvad add-on](https://tailscale.com/docs/features/exit-nodes/mullvad-exit-nodes), run `tailscale exit-node list`. Choose a Mullvad server and copy its Tailscale IPv4 address. Reserve a device slot for the proxy.
2. On the deploy machine, set `SWAY_MULLVAD_EXIT_NODE` in `deploy/config/sway.env` to that address. See [[deploy/config/sway.env.example]]. Use the Tailscale address even if the server has a public IP.
3. For an existing installation, run `kamal accessory boot legislation_proxy` from the repository root. Keep the Kamal Docker network limited to trusted containers. The proxy serves that network without authentication and publishes no host port.
4. On the Pi, run `docker exec -it sway-egress tailscale up --hostname=sway-egress --shields-up`. Follow the sign-in link and grant the new device Mullvad access in the Tailscale admin console. Keep the `sway-egress-state` Docker volume private. It holds this device's identity across restarts.
5. Run `docker exec sway-egress tailscale status` on the Pi. Allow ten seconds after authorization for [[deploy/legislation-proxy.sh|the accessory]] to select the configured exit node. If it stays unavailable, check `docker logs --tail 30 sway-egress` and `docker exec sway-egress tailscale exit-node list`.
6. On the Pi, run `docker run --rm --network kamal curlimages/curl --fail --max-time 15 --proxy http://sway-egress:8080 https://am.i.mullvad.net/connected`. Confirm that Mullvad reports a VPN connection. Compare with `curl https://am.i.mullvad.net/connected` on the host.
7. Run [[scripts/deploy.sh]] from the deploy machine. The web and job roles receive the private proxy URL. Repeat step 6 after the accessory restarts. During restarts, the proxy refuses new connections until Tailscale reports the configured exit online.

## Change or disable the proxy

Schedule these steps between pipeline runs. Disabling the proxy restores normal application routing, which can expose the host's public IP to providers.

1. To select a different server, update the exit address in the same deploy file, run `kamal accessory reboot legislation_proxy` and repeat the connection check.
2. To disable the proxy, clear the exit address and run [[scripts/deploy.sh]]. Verify that both application roles have rolled over before stopping the old accessory with `docker stop sway-egress` on the Pi.
3. To retire the identity, remove the device in the Tailscale admin console and release its Mullvad slot.
