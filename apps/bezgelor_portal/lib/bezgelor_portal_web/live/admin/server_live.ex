defmodule BezgelorPortalWeb.Admin.ServerLive do
  @moduledoc """
  Admin LiveView for server operations, all backed by `BezgelorWorld.Portal`:

  - server status (uptime, players, running zone instances)
  - announcements (ServerRealmBroadcast to everyone or to one zone, at a
    BroadcastTier)
  - a planned restart: a countdown everybody online is told, which can be called
    off (`BezgelorWorld.RestartNotice`)
  - connected players, with kick

  Maintenance mode and the message of the day were removed in the F1 cleanup:
  neither reached the game (see docs/research/2026-10-10-portal-audit.md). Messages
  shown at login are the login notices (`BezgelorPortalWeb.Admin.NoticesLive`).
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Portal

  @tiers [
    {"medium", "Centre screen + chat"},
    {"high", "Notification window + chat"},
    {"low", "Chat only"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      :timer.send_interval(10_000, self(), :refresh)
    end

    {:ok,
     socket
     |> assign(
       page_title: "Server Operations",
       permissions:
         socket.assigns.current_account
         |> Authorization.get_account_permissions()
         |> Enum.map(& &1.key),
       active_tab: :status,
       broadcast_form: %{"message" => "", "target" => "all", "tier" => "medium"},
       tiers: @tiers,
       restart_input: "15",
       server_start_time: get_server_start_time()
     )
     |> refresh(), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}

  # The zones are asked once per refresh.
  defp refresh(socket) do
    instances = Portal.list_zone_instances()

    assign(socket,
      connected_players: load_online_players(instances),
      zones: Portal.zone_player_counts(instances),
      zone_instance_count: length(instances),
      restart_minutes: Portal.restart_minutes_left()
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div>
        <h1 class="text-2xl font-bold">Server Operations</h1>
        <p class="text-base-content/70">Server status, announcements and connected players</p>
      </div>

      <div role="tablist" class="tabs tabs-boxed bg-base-100 p-1 w-fit">
        <button
          :for={tab <- [:status, :broadcast, :players]}
          type="button"
          role="tab"
          class={"tab #{if @active_tab == tab, do: "tab-active"}"}
          phx-click="change_tab"
          phx-value-tab={tab}
        >
          {tab_label(tab)}
        </button>
      </div>

      <%= case @active_tab do %>
        <% :status -> %>
          <.status_tab
            server_start_time={@server_start_time}
            player_count={length(@connected_players)}
            zone_instance_count={@zone_instance_count}
          />
        <% :broadcast -> %>
          <.broadcast_tab form={@broadcast_form} zones={@zones} tiers={@tiers} />
          <.restart_card minutes={@restart_minutes} input={@restart_input} />
        <% :players -> %>
          <.players_tab players={@connected_players} />
      <% end %>
    </div>
    """
  end

  attr :server_start_time, :any, required: true
  attr :player_count, :integer, required: true
  attr :zone_instance_count, :integer, required: true

  defp status_tab(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow max-w-2xl">
      <div class="card-body">
        <h2 class="card-title">Server Status</h2>
        <div class="space-y-4">
          <div class="flex justify-between items-center">
            <span class="text-base-content/70">Uptime</span>
            <span class="font-mono">{format_uptime(@server_start_time)}</span>
          </div>
          <div class="flex justify-between items-center">
            <span class="text-base-content/70">Connected Players</span>
            <span class="font-bold">{@player_count}</span>
          </div>
          <div class="flex justify-between items-center">
            <span class="text-base-content/70">Zone Instances</span>
            <a href="/admin/instances" class="link link-primary font-bold">{@zone_instance_count}</a>
          </div>
          <div class="flex justify-between items-center">
            <span class="text-base-content/70">Server Time</span>
            <span class="font-mono">{Calendar.strftime(DateTime.utc_now(), "%Y-%m-%d %H:%M:%S UTC")}</span>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :form, :map, required: true
  attr :zones, :list, required: true
  attr :tiers, :list, required: true

  defp broadcast_tab(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow max-w-2xl">
      <div class="card-body">
        <h2 class="card-title">Broadcast Message</h2>
        <p class="text-sm text-base-content/70">
          Sent in game as a realm announcement (ServerRealmBroadcast, as NexusForever's
          <code>!broadcast message</code>).
          For messages every player sees when they log in, use
          <a href="/admin/notices" class="link link-primary">Login Notices</a>.
        </p>

        <form method="post" id="broadcast-form" phx-submit="send_broadcast" class="mt-4 space-y-4">
          <div class="form-control">
            <label class="label"><span class="label-text">Target</span></label>
            <select name="target" class="select select-bordered">
              <option value="all" selected={@form["target"] == "all"}>All players</option>
              <option
                :for={zone <- @zones}
                value={zone.zone_id}
                selected={@form["target"] == to_string(zone.zone_id)}
              >
                {zone.zone_name} ({zone.player_count} online)
              </option>
            </select>
          </div>

          <div class="form-control">
            <label class="label"><span class="label-text">Display</span></label>
            <select name="tier" class="select select-bordered">
              <option :for={{value, label} <- @tiers} value={value} selected={@form["tier"] == value}>
                {label}
              </option>
            </select>
          </div>

          <div class="form-control">
            <label class="label"><span class="label-text">Message</span></label>
            <textarea
              name="message"
              class="textarea textarea-bordered"
              rows="3"
              placeholder="Enter your message..."
              required
            >{@form["message"]}</textarea>
          </div>

          <button type="submit" class="btn btn-primary">
            <.icon name="hero-megaphone" class="size-4" /> Send Broadcast
          </button>
        </form>
      </div>
    </div>
    """
  end

  attr :minutes, :integer, default: nil
  attr :input, :string, required: true

  defp restart_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow max-w-2xl mt-6">
      <div class="card-body">
        <h2 class="card-title">Restart Notice</h2>
        <p class="text-sm text-base-content/70">
          Everybody online, and everybody at character select, reads that the server restarts: now, again as
          the time runs down, and at the restart. Players who log in meanwhile are told too. This only tells the
          players; it does not restart the server.
        </p>
        <p class="text-sm text-base-content/70">
          The countdown is lost when the server process restarts. Announce it again if it is still needed.
        </p>

        <div :if={@minutes} id="restart-status" class="alert alert-warning mt-4">
          <span :if={@minutes > 0}>Restart announced: about {@minutes} min left.</span>
          <span :if={@minutes == 0}>The time is up: the players have read that the server restarts now.</span>
          <button type="button" id="cancel-restart" class="btn btn-sm" phx-click="cancel_restart">
            Call it off
          </button>
        </div>

        <form
          method="post"
          id="restart-form"
          phx-change="restart_input"
          phx-submit="announce_restart"
          class="mt-4 flex items-end gap-3"
        >
          <label class="form-control">
            <span class="label-text">Minutes until the restart</span>
            <input
              type="number"
              name="minutes"
              min="1"
              max={BezgelorWorld.RestartNotice.max_minutes()}
              value={@input}
              required
              class="input input-bordered w-32"
            />
          </label>
          <button type="submit" class="btn btn-primary">
            <.icon name="hero-clock" class="size-4" /> {if @minutes, do: "Announce a new time", else: "Announce restart"}
          </button>
        </form>
      </div>
    </div>
    """
  end

  attr :players, :list, required: true

  defp players_tab(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <div class="flex items-center justify-between">
          <h2 class="card-title">Connected Players ({length(@players)})</h2>
          <button
            :if={@players != []}
            type="button"
            class="btn btn-error btn-sm"
            phx-click="kick_all"
            data-confirm="Kick all connected players?"
          >
            <.icon name="hero-x-mark" class="size-4" /> Kick All
          </button>
        </div>

        <%= if Enum.empty?(@players) do %>
          <p class="text-base-content/50 mt-4">No players connected</p>
        <% else %>
          <div class="overflow-x-auto mt-4">
            <table class="table">
              <thead>
                <tr>
                  <th>Character</th>
                  <th>Account</th>
                  <th>Zone</th>
                  <th>Level</th>
                  <th>Actions</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={player <- @players} class="hover">
                  <td class="font-semibold">{player.character_name}</td>
                  <td class="text-sm text-base-content/70">{player.account_email}</td>
                  <td>{player.zone}</td>
                  <td>{player.level}</td>
                  <td>
                    <button
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="kick_player"
                      phx-value-id={player.account_id}
                      data-confirm={"Kick #{player.character_name}?"}
                    >
                      Kick
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  # Event handlers

  @impl true
  def handle_event("change_tab", %{"tab" => tab}, socket)
      when tab in ["status", "broadcast", "players"] do
    {:noreply, assign(socket, active_tab: String.to_existing_atom(tab))}
  end

  # Broadcasting needs events.broadcast_message, kicking server.kick_players (the page itself
  # server.view_logs, BezgelorPortalWeb.AdminPages).
  def handle_event("send_broadcast", %{"message" => message} = params, socket) do
    if "events.broadcast_message" in socket.assigns.permissions,
      do: send_broadcast(message, params, socket),
      else: denied(socket, "events.broadcast_message")
  end

  # What the operator typed stays in the field when the countdown draws the card again.
  def handle_event("restart_input", %{"minutes" => typed}, socket) when is_binary(typed),
    do: {:noreply, assign(socket, restart_input: typed)}

  def handle_event(event, params, socket) when event in ["announce_restart", "cancel_restart"] do
    if "events.broadcast_message" in socket.assigns.permissions,
      do: restart_notice(event, params, socket),
      else: denied(socket, "events.broadcast_message")
  end

  def handle_event("kick_player", params, socket) do
    if "server.kick_players" in socket.assigns.permissions,
      do: kick_player(params, socket),
      else: denied(socket, "server.kick_players")
  end

  def handle_event("kick_all", _params, socket) do
    if "server.kick_players" in socket.assigns.permissions,
      do: kick_all(socket),
      else: denied(socket, "server.kick_players")
  end

  defp denied(socket, key),
    do: {:noreply, put_flash(socket, :error, "You don't have the #{key} permission.")}

  defp send_broadcast(message, params, socket) do
    message = String.trim(message)
    target = Map.get(params, "target", "all")
    tier = parse_tier(Map.get(params, "tier", "medium"))

    if message == "" do
      {:noreply, put_flash(socket, :error, "Message is empty")}
    else
      count =
        case Integer.parse(target) do
          {zone_id, ""} -> Portal.broadcast_to_zone(zone_id, message, tier)
          _ -> Portal.broadcast_system_message(message, tier)
        end

      Authorization.log_action(socket.assigns.current_account, "server.broadcast", "system", nil, %{
        message: message,
        target: target,
        tier: tier,
        recipients: count
      })

      {:noreply,
       socket
       |> assign(broadcast_form: %{"message" => "", "target" => target, "tier" => to_string(tier)})
       |> put_flash(:info, "Broadcast sent to #{count} player(s)")}
    end
  end

  defp restart_notice("announce_restart", params, socket) do
    minutes =
      case Integer.parse(params["minutes"] || "") do
        {minutes, ""} -> minutes
        _ -> nil
      end

    case Portal.announce_restart(minutes) do
      {:ok, count} ->
        socket
        |> assign(restart_input: Integer.to_string(minutes))
        |> restart_told(
          "server.announce_restart",
          %{minutes: minutes, recipients: count},
          "Restart in #{minutes} min announced"
        )

      {:error, :minutes} ->
        max = BezgelorWorld.RestartNotice.max_minutes()
        {:noreply, put_flash(socket, :error, "Enter 1 to #{max} minutes")}

      {:error, :unavailable} ->
        {:noreply, put_flash(socket, :error, "The game server did not answer")}
    end
  end

  defp restart_notice("cancel_restart", _params, socket) do
    case Portal.cancel_restart() do
      {:ok, count} ->
        restart_told(
          socket,
          "server.cancel_restart",
          %{recipients: count},
          "Restart called off"
        )

      {:error, :not_announced} ->
        {:noreply, socket |> refresh() |> put_flash(:error, "No restart is announced")}

      {:error, :unavailable} ->
        {:noreply, put_flash(socket, :error, "The game server did not answer")}
    end
  end

  # (Connections, not players: bots and accounts at character select are among them.)
  defp restart_told(socket, action, details, done) do
    Authorization.log_action(socket.assigns.current_account, action, "system", nil, details)

    {:noreply,
     socket
     |> refresh()
     |> put_flash(:info, "#{done}: told #{details.recipients} connection(s)")}
  end

  defp kick_player(%{"id" => id_str}, socket) do
    admin = socket.assigns.current_account

    with {account_id, ""} <- Integer.parse(id_str),
         :ok <- Portal.kick_player(account_id, "Kicked by administrator") do
      Authorization.log_action(admin, "server.kick_player", "account", account_id, %{})
      {:noreply, socket |> put_flash(:info, "Player kicked") |> refresh()}
    else
      {:error, :not_online} -> {:noreply, put_flash(socket, :error, "Player is not online")}
      _ -> {:noreply, put_flash(socket, :error, "Invalid player ID")}
    end
  end

  defp kick_all(socket) do
    players = socket.assigns.connected_players
    Enum.each(players, &Portal.kick_player(&1.account_id, "Server-wide kick by administrator"))

    Authorization.log_action(socket.assigns.current_account, "server.kick_all", "system", nil, %{
      player_count: length(players)
    })

    {:noreply,
     socket
     |> put_flash(:info, "All players kicked (#{length(players)})")
     |> assign(connected_players: [])}
  end

  # Helpers

  defp parse_tier("high"), do: :high
  defp parse_tier("low"), do: :low
  defp parse_tier(_), do: :medium

  defp tab_label(:status), do: "Server Status"
  defp tab_label(:broadcast), do: "Broadcast"
  defp tab_label(:players), do: "Players"

  defp format_uptime(start_time) do
    diff = DateTime.diff(DateTime.utc_now(), start_time, :second)
    days = div(diff, 86400)
    hours = div(rem(diff, 86400), 3600)
    minutes = div(rem(diff, 3600), 60)
    seconds = rem(diff, 60)

    cond do
      days > 0 -> "#{days}d #{hours}h #{minutes}m"
      hours > 0 -> "#{hours}h #{minutes}m #{seconds}s"
      true -> "#{minutes}m #{seconds}s"
    end
  end

  # Levels and addresses are read for all players at once: two queries however many are online.
  defp load_online_players(instances) do
    zone_names = Map.new(instances, &{&1.zone_id, &1.zone_name})
    players = Portal.list_online_players()
    levels = players |> Enum.map(& &1.character_id) |> Enum.reject(&is_nil/1) |> BezgelorDb.Characters.levels()
    emails = players |> Enum.map(& &1.account_id) |> BezgelorDb.Accounts.emails()

    players
    |> Enum.map(fn player ->
      %{
        account_id: player.account_id,
        character_name: player.character_name,
        account_email: emails[player.account_id] || "Unknown",
        zone: Map.get(zone_names, player.zone_id) || "World #{inspect(player.zone_id)}",
        level: levels[player.character_id] || "?"
      }
    end)
    |> Enum.sort_by(& &1.character_name)
  end

  defp get_server_start_time do
    {total_ms, _since_last} = :erlang.statistics(:wall_clock)
    DateTime.utc_now() |> DateTime.add(-div(total_ms, 1000), :second)
  end
end
