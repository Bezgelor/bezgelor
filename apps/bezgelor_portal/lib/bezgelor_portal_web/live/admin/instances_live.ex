defmodule BezgelorPortalWeb.Admin.InstancesLive do
  @moduledoc """
  Admin LiveView for the running zone instances (`BezgelorWorld.Zone.Instance`):

  - every zone instance (open worlds are instance 1; instanced worlds have one
    per group or player), its players and creatures, the players in one, and
    kicking a player with `server.kick_players`;
  - the instanced maps (F4, `BezgelorWorld.Instances`): per world, each
    instance's kind, difficulty, owner (the group and its leader, or the
    player: the map lock), the players inside, the characters saved to it
    (lockouts) and the encounters defeated; resetting one (its players go to
    their return locations; optionally its lockouts too) with `instances.close`;
  - sending an online player into an instance (its group's or its own, or a
    given instance) with `characters.teleport`.

  Each action's key is checked on the server for every event (`BezgelorPortalWeb.AdminEvents`).
  Kicks, resets and teleports are written to the audit log (`server.kick_player`, `instance.reset`,
  `instance.teleport_player`). A character's lockouts are on its page
  (`CharacterInstancesComponent`).
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Portal

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(5_000, self(), :refresh)
    permissions = socket.assigns.current_account |> Authorization.get_account_permissions() |> Enum.map(& &1.key)

    {:ok,
     socket
     |> assign(page_title: "Zone Instances", selected: nil, permissions: permissions, notice: nil)
     |> refresh(), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}

  defp refresh(socket) do
    instances = Portal.list_zone_instances()

    players =
      case socket.assigns[:selected] do
        {zone_id, instance_id} -> Portal.zone_instance_players(zone_id, instance_id)
        nil -> []
      end

    assign(socket, instances: instances, players: players, maps: Portal.list_instanced_maps())
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div>
        <h1 class="text-2xl font-bold">Zone Instances</h1>
        <p class="text-base-content/70">
          One process per running zone instance; each owns its players and creatures.
          Instanced worlds (dungeons, expeditions, raids) have one instance per group or player.
        </p>
      </div>

      <div :if={@notice} id="instances-notice" class={"alert #{if elem(@notice, 0) == :ok, do: "alert-success", else: "alert-error"} py-2"}>
        {elem(@notice, 1)}
      </div>

      <div class="stats shadow bg-base-100">
        <div class="stat">
          <div class="stat-title">Zone instances</div>
          <div class="stat-value">{length(@instances)}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Instanced maps</div>
          <div class="stat-value">{length(@maps)}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Players in zones</div>
          <div class="stat-value">{Enum.sum(Enum.map(@instances, & &1.player_count))}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Creatures</div>
          <div class="stat-value">{Enum.sum(Enum.map(@instances, & &1.creature_count))}</div>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Instanced maps</h2>
          <p :if={@maps == []} class="text-base-content/50">No instanced maps running</p>
          <div :if={@maps != []} class="overflow-x-auto">
            <table id="instanced-maps" class="table table-sm">
              <thead>
                <tr>
                  <th>World</th>
                  <th>Instance</th>
                  <th>Kind</th>
                  <th>Difficulty</th>
                  <th>Map lock (owner)</th>
                  <th>Players</th>
                  <th>Saved characters</th>
                  <th>Defeated</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={m <- @maps} id={"map-#{m.world_id}-#{m.instance_id}"}>
                  <td class="font-semibold">{m.world_name} <span class="text-base-content/50">({m.world_id})</span></td>
                  <td>{m.instance_id}</td>
                  <td>{m.kind}</td>
                  <td>{m.difficulty}{if m.prime_level > 0, do: " (prime #{m.prime_level})"}</td>
                  <td>{m.owner}</td>
                  <td>
                    {Enum.map_join(m.players, ", ", & &1.name)}{if m.players == [], do: "-"}
                    <span class="text-base-content/50">({length(m.players)}/{m.max_players})</span>
                    <span :if={m.empty_for_s} class="badge badge-ghost badge-sm">empty {m.empty_for_s}s</span>
                  </td>
                  <td>{Enum.map_join(m.saved, ", ", & &1.name)}{if m.saved == [], do: "-"}</td>
                  <td>{Enum.join(m.defeated, ", ")}</td>
                  <td :if={"instances.close" in @permissions} class="whitespace-nowrap">
                    <button
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="reset_instance"
                      phx-value-world={m.world_id}
                      phx-value-instance={m.instance_id}
                      data-confirm={"Reset #{m.world_name} instance #{m.instance_id}? Its players are sent out."}
                    >
                      Reset
                    </button>
                    <button
                      :if={m.saved != []}
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="reset_instance"
                      phx-value-world={m.world_id}
                      phx-value-instance={m.instance_id}
                      phx-value-lockouts="true"
                      data-confirm="Reset it and clear its lockouts?"
                    >
                      Reset + lockouts
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <form method="post" :if={"characters.teleport" in @permissions} id="teleport-into-instance" phx-submit="teleport_into" class="flex flex-wrap items-end gap-2 mt-4">
            <label class="form-control">
              <span class="label-text">Online character id</span>
              <input type="number" name="character_id" class="input input-bordered input-sm w-36" required />
            </label>
            <label class="form-control">
              <span class="label-text">World id</span>
              <input type="number" name="world_id" class="input input-bordered input-sm w-28" required />
            </label>
            <label class="form-control">
              <span class="label-text">Instance (optional)</span>
              <input type="number" name="instance_id" class="input input-bordered input-sm w-28" />
            </label>
            <label class="form-control">
              <span class="label-text">Difficulty</span>
              <select name="difficulty" class="select select-bordered select-sm">
                <option value="0">Normal</option>
                <option value="1">Veteran</option>
              </select>
            </label>
            <button type="submit" class="btn btn-primary btn-sm">Teleport player into instance</button>
          </form>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Running zone instances</h2>
          <p :if={@instances == []} class="text-base-content/50">No zone instances running</p>
          <div :if={@instances != []} class="overflow-x-auto">
            <table id="zone-instances" class="table">
              <thead>
                <tr>
                  <th>Zone</th>
                  <th>World</th>
                  <th>Instance</th>
                  <th>Players</th>
                  <th>Creatures</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={i <- @instances}
                  class={"hover #{if @selected == {i.zone_id, i.instance_id}, do: "bg-base-200"}"}
                >
                  <td class="font-semibold">{i.zone_name}</td>
                  <td>{i.zone_id}</td>
                  <td>{i.instance_id}</td>
                  <td>{i.player_count}</td>
                  <td>{i.creature_count}</td>
                  <td>
                    <button
                      type="button"
                      class="btn btn-ghost btn-xs"
                      phx-click="select"
                      phx-value-zone={i.zone_id}
                      phx-value-instance={i.instance_id}
                    >
                      Players
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div :if={@selected} class="card bg-base-100 shadow">
        <div class="card-body">
          <div class="flex items-center justify-between">
            <h2 class="card-title">
              Players in world {elem(@selected, 0)}, instance {elem(@selected, 1)}
            </h2>
            <button class="btn btn-ghost btn-sm" phx-click="deselect">
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>
          <p :if={@players == []} class="text-base-content/50">No players</p>
          <table :if={@players != []} class="table table-sm">
            <thead>
              <tr>
                <th>Character</th>
                <th>Account</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={p <- @players}>
                <td>
                  <a href={"/admin/characters/#{p.character_id}"} class="link link-hover">
                    {p.character_name}
                  </a>
                </td>
                <td>{p.account_id}</td>
                <td>
                  <button
                    :if={"server.kick_players" in @permissions}
                    class="btn btn-ghost btn-xs text-error"
                    phx-click="kick"
                    phx-value-account={p.account_id}
                    data-confirm={"Kick #{p.character_name}?"}
                  >
                    Kick
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("select", %{"zone" => zone, "instance" => instance}, socket) do
    with {zone_id, ""} <- Integer.parse(zone), {instance_id, ""} <- Integer.parse(instance) do
      {:noreply, socket |> assign(selected: {zone_id, instance_id}) |> refresh()}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("deselect", _, socket), do: {:noreply, assign(socket, selected: nil, players: [])}

  def handle_event("kick", %{"account" => account}, socket) do
    with {account_id, ""} <- Integer.parse(account),
         :ok <- Portal.kick_player(account_id, "Kicked by administrator") do
      Authorization.log_action(socket.assigns.current_account, "server.kick_player", "account", account_id, %{})
      {:noreply, socket |> put_flash(:info, "Player kicked") |> refresh()}
    else
      {:error, :not_online} -> {:noreply, put_flash(socket, :error, "Player is not online")}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("reset_instance", %{"world" => world, "instance" => instance} = params, socket) do
    lockouts? = params["lockouts"] == "true"

    with true <- "instances.close" in socket.assigns.permissions,
         {world_id, ""} <- Integer.parse(world),
         {instance_id, ""} <- Integer.parse(instance),
         :ok <- Portal.reset_instance({world_id, instance_id}, lockouts: lockouts?) do
      Authorization.log_action(socket.assigns.current_account, "instance.reset", "instance", instance_id, %{
        world_id: world_id,
        lockouts: lockouts?
      })

      {:noreply, socket |> assign(notice: {:ok, "Instance #{world_id}/#{instance_id} reset"}) |> refresh()}
    else
      false -> {:noreply, assign(socket, notice: {:error, "Needs instances.close"})}
      {:error, reason} -> {:noreply, assign(socket, notice: {:error, "Reset failed: #{inspect(reason)}"})}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("teleport_into", params, socket) do
    with true <- "characters.teleport" in socket.assigns.permissions,
         {character_id, ""} <- Integer.parse(params["character_id"] || ""),
         {world_id, ""} <- Integer.parse(params["world_id"] || "") do
      opts =
        %{difficulty: String.to_integer(params["difficulty"] || "0")}
        |> then(fn opts ->
          case Integer.parse(params["instance_id"] || "") do
            {id, ""} -> Map.put(opts, :instance_id, id)
            _ -> opts
          end
        end)

      case Portal.teleport_into_instance(character_id, world_id, opts) do
        :ok ->
          Authorization.log_action(socket.assigns.current_account, "instance.teleport_player", "character", character_id, %{
            world_id: world_id,
            instance_id: opts[:instance_id],
            difficulty: opts.difficulty
          })

          {:noreply, socket |> assign(notice: {:ok, "Character #{character_id} is on its way to world #{world_id}"}) |> refresh()}

        {:error, reason} ->
          {:noreply, assign(socket, notice: {:error, "Teleport failed: #{inspect(reason)}"})}
      end
    else
      false -> {:noreply, assign(socket, notice: {:error, "Needs characters.teleport"})}
      _ -> {:noreply, assign(socket, notice: {:error, "Character id and world id are numbers"})}
    end
  end
end
