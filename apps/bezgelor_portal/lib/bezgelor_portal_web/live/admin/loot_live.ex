defmodule BezgelorPortalWeb.Admin.LootLive do
  @moduledoc """
  Admin loot page (`BezgelorWorld.Loot`, through `BezgelorWorld.Portal`):

    * **Tables** - a creature's resolved loot table at a level (profile, tier
      rates with the realm multipliers, credits range, junk, materials, gear
      per quality, optionally for one class), and where an item drops from.
    * **Simulator** - kill a creature N times and see what dropped (credits,
      per-source and per-quality rates, top items). Large runs are async.
    * **Drops** - the most recent loot handed out realm-wide (refreshed every
      5 s) and the pinatas lying on the ground in every zone instance.
    * **Multipliers** - the realm's credits, gear, junk and materials
      multipliers; changing one needs `loot.manage` and is written to the
      admin audit log (`loot.set_multiplier`, by `Portal.set_loot_multiplier/3`).

  Viewing needs `loot.view`.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Loot.Inspect
  alias BezgelorWorld.Portal

  @tabs ~w(tables simulator drops multipliers)a
  @classes [{"Any class", ""}, {"Warrior", "1"}, {"Engineer", "2"}, {"Esper", "3"}, {"Medic", "4"}, {"Stalker", "5"}, {"Spellslinger", "7"}]
  @multipliers ~w(credits gear junk materials)
  @max_kills 100_000
  @async_above 20_000

  @impl true
  def mount(_params, _session, socket) do
    permissions = Authorization.get_account_permissions(socket.assigns.current_account) |> Enum.map(& &1.key)
    if connected?(socket), do: :timer.send_interval(5_000, self(), :refresh)

    {:ok,
     socket
     |> assign(
       page_title: "Loot",
       permissions: permissions,
       tabs: @tabs,
       active_tab: :tables,
       classes: @classes,
       multiplier_names: @multipliers,
       creature_form: %{"creature_id" => "", "level" => "10", "class_id" => ""},
       item_form: %{"item_id" => ""},
       table: nil,
       table_error: nil,
       sources: nil,
       sim_form: %{"creature_id" => "", "level" => "10", "kills" => "1000", "class_id" => ""},
       sim: nil,
       sim_error: nil,
       sim_running: false
     )
     |> refresh(), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab =
      case params["tab"] do
        t when t in ["tables", "simulator", "drops", "multipliers"] -> String.to_existing_atom(t)
        _ -> :tables
      end

    {:noreply, assign(socket, active_tab: tab)}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}

  defp refresh(socket) do
    if can?(socket, "loot.view") do
      assign(socket,
        recent: Portal.recent_drops(100),
        active: Portal.active_loot(),
        multipliers: Portal.loot_multipliers()
      )
    else
      assign(socket, recent: [], active: [], multipliers: %{})
    end
  end

  defp can?(socket, key), do: key in socket.assigns.permissions

  # -- events ------------------------------------------------------------------------

  @impl true
  def handle_event("lookup_creature", %{"creature" => form}, socket) do
    with true <- can?(socket, "loot.view"),
         {:ok, id} <- int(form["creature_id"]),
         {:ok, level} <- int(form["level"], 10),
         {:ok, table} <- Portal.loot_table(id, max(level, 1), class(form["class_id"])) do
      {:noreply, assign(socket, creature_form: form, table: table, table_error: nil)}
    else
      {:error, :unknown_creature} -> {:noreply, assign(socket, creature_form: form, table: nil, table_error: "No such creature")}
      _ -> {:noreply, assign(socket, creature_form: form, table: nil, table_error: "Enter a creature id and a level")}
    end
  end

  def handle_event("lookup_item", %{"item" => form}, socket) do
    with true <- can?(socket, "loot.view"),
         {:ok, id} <- int(form["item_id"]) do
      {:noreply, assign(socket, item_form: form, sources: Portal.loot_item_sources(id))}
    else
      _ -> {:noreply, assign(socket, item_form: form, sources: nil)}
    end
  end

  def handle_event("simulate", %{"sim" => form}, socket) do
    with true <- can?(socket, "loot.view"),
         {:ok, id} <- int(form["creature_id"]),
         {:ok, level} <- int(form["level"], 10),
         {:ok, kills} <- int(form["kills"], 1000) do
      kills = kills |> max(1) |> min(@max_kills)
      level = max(level, 1)
      opts = [class_id: class(form["class_id"])]
      socket = assign(socket, sim_form: form, sim_error: nil)

      if kills > @async_above do
        {:noreply,
         socket
         |> assign(sim_running: true)
         |> start_async(:simulate, fn -> Portal.simulate_loot(id, level, kills, opts) end)}
      else
        {:noreply, sim_result(socket, Portal.simulate_loot(id, level, kills, opts))}
      end
    else
      _ -> {:noreply, assign(socket, sim_form: form, sim: nil, sim_error: "Enter a creature id, a level and a number of kills")}
    end
  end

  def handle_event("set_multiplier", %{"name" => name, "value" => value}, socket) do
    with true <- can?(socket, "loot.manage") || {:error, :forbidden},
         {v, ""} <- Float.parse(String.trim(value)),
         {:ok, new} <- Portal.set_loot_multiplier(socket.assigns.current_account, name, v) do
      {:noreply, socket |> put_flash(:info, "#{String.capitalize(name)} multiplier set to #{new}") |> refresh()}
    else
      {:error, :forbidden} -> {:noreply, put_flash(socket, :error, "You need the loot.manage permission")}
      _ -> {:noreply, put_flash(socket, :error, "Enter a number from 0 to 10")}
    end
  end

  @impl true
  def handle_async(:simulate, {:ok, result}, socket),
    do: {:noreply, socket |> assign(sim_running: false) |> sim_result(result)}

  def handle_async(:simulate, {:exit, reason}, socket),
    do: {:noreply, assign(socket, sim_running: false, sim: nil, sim_error: "Simulation failed: #{inspect(reason)}")}

  defp sim_result(socket, {:ok, sim}), do: assign(socket, sim: sim, sim_error: nil)
  defp sim_result(socket, {:error, :unknown_creature}), do: assign(socket, sim: nil, sim_error: "No such creature")
  defp sim_result(socket, _), do: assign(socket, sim: nil, sim_error: "Simulation failed")

  defp int(value, default \\ nil)
  defp int(v, default) when v in [nil, ""] and is_integer(default), do: {:ok, default}

  defp int(v, _default) when is_binary(v) do
    case Integer.parse(String.trim(v)) do
      {n, ""} when n >= 0 -> {:ok, n}
      _ -> :error
    end
  end

  defp int(_, _), do: :error

  defp class(v) do
    case int(v) do
      {:ok, n} when n > 0 -> n
      _ -> nil
    end
  end

  # -- render ------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div>
        <h1 class="text-2xl font-bold">Loot</h1>
        <p class="text-base-content/70">
          Loot tables generated from the client data, rates from config times the realm multipliers
        </p>
      </div>

      <div :if={"loot.view" not in @permissions} class="alert alert-warning">
        You need the loot.view permission to see loot.
      </div>

      <div :if={"loot.view" in @permissions} class="space-y-6">
        <div role="tablist" class="tabs tabs-boxed bg-base-100 p-1 w-fit">
          <.link
            :for={tab <- @tabs}
            patch={~p"/admin/loot?tab=#{tab}"}
            role="tab"
            class={"tab #{if @active_tab == tab, do: "tab-active"}"}
          >
            {tab_label(tab)}
          </.link>
        </div>

        <.tables_tab
          :if={@active_tab == :tables}
          creature_form={@creature_form}
          item_form={@item_form}
          classes={@classes}
          table={@table}
          table_error={@table_error}
          sources={@sources}
        />
        <.simulator_tab
          :if={@active_tab == :simulator}
          form={@sim_form}
          classes={@classes}
          sim={@sim}
          error={@sim_error}
          running={@sim_running}
        />
        <.drops_tab :if={@active_tab == :drops} recent={@recent} active={@active} />
        <.multipliers_tab
          :if={@active_tab == :multipliers}
          multipliers={@multipliers}
          names={@multiplier_names}
          can_manage={"loot.manage" in @permissions}
        />
      </div>
    </div>
    """
  end

  defp tab_label(:tables), do: "Tables"
  defp tab_label(:simulator), do: "Drop simulator"
  defp tab_label(:drops), do: "Recent drops"
  defp tab_label(:multipliers), do: "Realm multipliers"

  attr :creature_form, :map, required: true
  attr :item_form, :map, required: true
  attr :classes, :list, required: true
  attr :table, :map
  attr :table_error, :string
  attr :sources, :map

  defp tables_tab(assigns) do
    ~H"""
    <div class="grid gap-6 lg:grid-cols-3">
      <div class="card bg-base-100 shadow lg:col-span-2">
        <div class="card-body">
          <h2 class="card-title">By creature</h2>
          <form method="post" id="creature-form" phx-submit="lookup_creature" class="flex flex-wrap gap-2 items-end">
            <label class="form-control">
              <span class="label-text">Creature id</span>
              <input type="text" name="creature[creature_id]" value={@creature_form["creature_id"]} class="input input-bordered input-sm w-32" />
            </label>
            <label class="form-control">
              <span class="label-text">Level</span>
              <input type="text" name="creature[level]" value={@creature_form["level"]} class="input input-bordered input-sm w-20" />
            </label>
            <label class="form-control">
              <span class="label-text">Class</span>
              <select name="creature[class_id]" class="select select-bordered select-sm">
                <option :for={{label, v} <- @classes} value={v} selected={@creature_form["class_id"] == v}>{label}</option>
              </select>
            </label>
            <button type="submit" class="btn btn-primary btn-sm">Show table</button>
          </form>
          <p :if={@table_error} class="text-error">{@table_error}</p>
          <.creature_table :if={@table} table={@table} />
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">By item</h2>
          <form method="post" id="item-form" phx-submit="lookup_item" class="flex gap-2 items-end">
            <label class="form-control">
              <span class="label-text">Item id</span>
              <input type="text" name="item[item_id]" value={@item_form["item_id"]} class="input input-bordered input-sm w-32" />
            </label>
            <button type="submit" class="btn btn-primary btn-sm">Where does it drop?</button>
          </form>
          <.item_sources :if={@sources} sources={@sources} />
        </div>
      </div>
    </div>
    """
  end

  attr :table, :map, required: true

  defp creature_table(assigns) do
    ~H"""
    <div id="creature-table" class="space-y-4">
      <div class="grid grid-cols-2 md:grid-cols-4 gap-2 text-sm">
        <div><span class="text-base-content/60">Name</span><br />{@table.profile.name || "?"} ({@table.profile.creature_id})</div>
        <div><span class="text-base-content/60">Family</span><br />{@table.profile.family || "none (object)"} / {@table.profile.body || "-"}</div>
        <div>
          <span class="text-base-content/60">Difficulty</span><br />
          {@table.profile.difficulty_id}: {@table.profile.rank || "-"} {@table.profile.group || ""}
        </div>
        <div>
          <span class="text-base-content/60">Tier</span><br />
          {@table.profile.tier || "-"}, level {@table.profile.level}
          <span :if={@table.profile.hard_tag} class="badge badge-warning badge-sm">hard tag</span>
          <span :if={!@table.profile.hard_tag} class="badge badge-ghost badge-sm">soft kill</span>
        </div>
      </div>

      <p :if={!@table.lootable} class="alert alert-info">This creature drops nothing (no family or no difficulty).</p>

      <div :if={@table.lootable} class="space-y-4">
        <div class="overflow-x-auto">
          <table class="table table-sm">
            <thead>
              <tr><th>Credits (copper)</th><th>Junk</th><th>Materials</th><th>Sign</th><th>Gear</th></tr>
            </thead>
            <tbody>
              <tr>
                <td>{@table.credits.min}-{@table.credits.max} (x{@table.multipliers.credits})</td>
                <td>{pct(Map.get(@table.tier, :junk, 0) * @table.multipliers.junk)} up to {Map.get(@table.tier, :junk_max, 1)}</td>
                <td>{pct(Map.get(@table.tier, :material, 0) * @table.multipliers.materials)} up to {Map.get(@table.tier, :material_max, 1)}</td>
                <td>{pct(Map.get(@table.tier, :sign, 0) * @table.multipliers.materials)}</td>
                <td>
                  <span :for={{q, p} <- Map.get(@table.tier, :gear, [])} class="mr-2">
                    <.quality q={q} /> {pct(p * @table.multipliers.gear)}
                  </span>
                  <span :if={Map.get(@table.tier, :gear_guaranteed, 0) > 0}>
                    + {@table.tier.gear_guaranteed} guaranteed
                  </span>
                  <span :if={@table.boss_list? and Map.get(@table.tier, :gear_guaranteed, 0) == 0}>
                    , else one piece at {pct(min(@table.multipliers.gear, 1.0))}
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div>
          <h3 class="font-semibold">Junk</h3>
          <p :if={@table.junk == []} class="text-base-content/50">None</p>
          <ul class="text-sm">
            <li :for={j <- @table.junk}><.quality q={j.q} /> {j.name} (power {j.pl})</li>
          </ul>
        </div>

        <div>
          <h3 class="font-semibold">Materials</h3>
          <p :if={@table.materials.kinds == []} class="text-base-content/50">None for this body type</p>
          <ul class="text-sm">
            <li :for={{kind, items} <- @table.materials.tiers}>
              {kind}: {Enum.map_join(items, ", ", &"#{&1.name} (#{&1.pl})")}
            </li>
            <li :if={@table.materials.family_meat != []}>
              family meat: {Enum.map_join(@table.materials.family_meat, ", ", & &1.name)}
            </li>
          </ul>
        </div>

        <div>
          <h3 class="font-semibold">Gear candidates</h3>
          <ul :if={@table.boss != []} id="boss-list" class="text-sm">
            <li>The boss's own list, by recorded drops:</li>
            <li :for={i <- @table.boss}><.quality q={i.q} /> {i.name} ({i.n})</li>
          </ul>
          <ul :if={@table.boss == []} class="text-sm">
            <li :if={@table.item_level_cap} id="item-level-cap">
              Up to item level {@table.item_level_cap}; a quality with no piece so low gives one of the next below.
            </li>
            <li :for={{q, g} <- Enum.sort(@table.gear)}>
              <.quality q={q} /> {g.count} items
              <span :if={g.sample != []} class="text-base-content/60">
                - {Enum.map_join(g.sample, ", ", & &1.name)}
              </span>
            </li>
          </ul>
        </div>
      </div>
    </div>
    """
  end

  attr :sources, :map, required: true

  defp item_sources(assigns) do
    ~H"""
    <div id="item-sources" class="text-sm space-y-1">
      <p class="font-semibold">{@sources.name} ({@sources.item_id})</p>
      <p :for={f <- @sources.family_junk}>Junk of family <b>{f.family}</b> ({f.body})</p>
      <p :for={b <- @sources.generic_junk}>Generic {b} junk</p>
      <p :for={m <- @sources.materials}>Material: {m.kind}, power {m.power_level}</p>
      <p :for={f <- @sources.family_meat}>Meat of family <b>{f.family}</b></p>
      <p :if={@sources.sign}>Runecrafting sign (any creature, low chance)</p>
      <p :if={@sources.gear}>
        World-drop gear: <.quality q={@sources.gear.q} /> required level {@sources.gear.rl}
      </p>
      <p :for={b <- @sources.bosses}>Own list of the boss <b>{b.name}</b> ({b.creature_id})</p>
      <p
        :if={@sources.family_junk == [] and @sources.generic_junk == [] and @sources.materials == [] and
               @sources.family_meat == [] and !@sources.sign and is_nil(@sources.gear) and @sources.bosses == []}
        class="text-base-content/50"
      >
        Not in any loot table (quest, vendor, crafted or unused)
      </p>
    </div>
    """
  end

  attr :form, :map, required: true
  attr :classes, :list, required: true
  attr :sim, :map
  attr :error, :string
  attr :running, :boolean

  defp simulator_tab(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h2 class="card-title">Drop simulator</h2>
        <form method="post" id="sim-form" phx-submit="simulate" class="flex flex-wrap gap-2 items-end">
          <label class="form-control">
            <span class="label-text">Creature id</span>
            <input type="text" name="sim[creature_id]" value={@form["creature_id"]} class="input input-bordered input-sm w-32" />
          </label>
          <label class="form-control">
            <span class="label-text">Level</span>
            <input type="text" name="sim[level]" value={@form["level"]} class="input input-bordered input-sm w-20" />
          </label>
          <label class="form-control">
            <span class="label-text">Kills (max 100000)</span>
            <input type="text" name="sim[kills]" value={@form["kills"]} class="input input-bordered input-sm w-28" />
          </label>
          <label class="form-control">
            <span class="label-text">Looter class</span>
            <select name="sim[class_id]" class="select select-bordered select-sm">
              <option :for={{label, v} <- @classes} value={v} selected={@form["class_id"] == v}>{label}</option>
            </select>
          </label>
          <button type="submit" class="btn btn-primary btn-sm" disabled={@running}>Run</button>
        </form>
        <p :if={@running} class="text-base-content/60">Simulating...</p>
        <p :if={@error} class="text-error">{@error}</p>

        <div :if={@sim} id="sim-result" class="space-y-4">
          <p>
            {@sim.name || @sim.creature_id} ({@sim.tier}, level {@sim.level}) killed {@sim.kills} times.
            Credits: mean {Float.round(@sim.credits.mean / 1, 1)}, min {@sim.credits.min}, max {@sim.credits.max}, total {@sim.credits.total}.
          </p>
          <div class="flex flex-wrap gap-4 text-sm">
            <span :for={{source, rate} <- @sim.by_source}>{source}: {pct(rate)} of kills</span>
          </div>
          <div class="flex flex-wrap gap-4 text-sm">
            <span :for={{q, rate} <- Enum.sort(@sim.by_quality)}><.quality q={q} /> {per_kill(rate)} per kill</span>
          </div>
          <table class="table table-sm">
            <thead><tr><th>Item</th><th>Quality</th><th>Source</th><th>Drops</th><th>Per kill</th><th>Count</th></tr></thead>
            <tbody>
              <tr :for={i <- Enum.take(@sim.items, 50)}>
                <td>{i.name} ({i.item_id})</td>
                <td><.quality q={i.quality} /></td>
                <td>{i.source}</td>
                <td>{i.drops}</td>
                <td>{per_kill(i.drops / @sim.kills)}</td>
                <td>{i.count}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  attr :recent, :list, required: true
  attr :active, :list, required: true

  defp drops_tab(assigns) do
    assigns = assign(assigns, per_zone: Enum.frequencies_by(assigns.active, &{&1.zone_id, &1.instance_id}))

    ~H"""
    <div class="space-y-6">
      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Recent drops</h2>
          <p :if={@recent == []} class="text-base-content/50">Nothing looted since the server started</p>
          <table :if={@recent != []} id="recent-drops" class="table table-sm">
            <thead>
              <tr><th>When</th><th>Character</th><th>Loot</th><th>Quality</th><th>Creature</th><th>Zone</th><th>How</th></tr>
            </thead>
            <tbody>
              <tr :for={d <- @recent}>
                <td>{Calendar.strftime(d.at, "%H:%M:%S")}</td>
                <td><a href={"/admin/characters/#{d.character_id}"} class="link link-hover">{d.character_name}</a></td>
                <td>
                  <span :if={d.item_id}>{Inspect.item_name(d.item_id)} x{d.count}</span>
                  <span :if={!d.item_id}>{d.credits} copper</span>
                </td>
                <td><.quality :if={d.item_id} q={d.quality} /></td>
                <td>{d.creature_id}</td>
                <td>{d.zone_id}</td>
                <td>{how(d.how)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Pinatas on the ground ({length(@active)})</h2>
          <p :if={@active == []} class="text-base-content/50">None</p>
          <div :if={@active != []} class="flex flex-wrap gap-2 text-sm">
            <span :for={{{z, i}, n} <- @per_zone} class="badge badge-outline">zone {z}/{i}: {n}</span>
          </div>
          <table :if={@active != []} id="active-loot" class="table table-sm">
            <thead><tr><th>Zone</th><th>Loot</th><th>Rule</th><th>State</th><th>Party</th><th>Age</th></tr></thead>
            <tbody>
              <tr :for={a <- @active}>
                <td>{a.zone_id}/{a.instance_id}</td>
                <td>
                  <span :if={a.item_id}><.quality q={a.quality} /> {Inspect.item_name(a.item_id)} x{a.count}</span>
                  <span :if={!a.item_id}>{a.count} copper</span>
                </td>
                <td>{a.rule}</td>
                <td>{a.state}</td>
                <td>{length(a.members)}</td>
                <td>{a.age_s}s</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  attr :multipliers, :map, required: true
  attr :names, :list, required: true
  attr :can_manage, :boolean, required: true

  defp multipliers_tab(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h2 class="card-title">Realm multipliers</h2>
        <p class="text-base-content/70 text-sm">
          Applied to every kill from now on: credits per kill, and the chances of gear, junk and
          materials (a chance is capped at 100%). Changes go to the audit log.
        </p>
        <p :if={!@can_manage} class="alert alert-info">You need the loot.manage permission to change them.</p>
        <table id="multipliers" class="table table-sm w-fit">
          <tbody>
            <tr :for={name <- @names}>
              <td class="font-semibold">{name}</td>
              <td>x{Map.get(@multipliers, String.to_existing_atom(name), 1.0)}</td>
              <td>
                <form method="post" :if={@can_manage} id={"multiplier-#{name}"} phx-submit="set_multiplier" class="flex gap-2">
                  <input type="hidden" name="name" value={name} />
                  <input type="text" name="value" value={Map.get(@multipliers, String.to_existing_atom(name), 1.0)} class="input input-bordered input-sm w-24" />
                  <button type="submit" class="btn btn-sm">Set</button>
                </form>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  attr :q, :integer, required: true

  defp quality(assigns) do
    ~H"""
    <span class={"badge badge-sm #{quality_class(@q)}"}>{quality_name(@q)}</span>
    """
  end

  defp quality_name(1), do: "grey"
  defp quality_name(2), do: "white"
  defp quality_name(3), do: "green"
  defp quality_name(4), do: "blue"
  defp quality_name(5), do: "purple"
  defp quality_name(6), do: "orange"
  defp quality_name(7), do: "pink"
  defp quality_name(q), do: "q#{q}"

  defp quality_class(1), do: "badge-neutral"
  defp quality_class(2), do: "badge-ghost"
  defp quality_class(3), do: "badge-success"
  defp quality_class(4), do: "badge-info"
  defp quality_class(5), do: "badge-secondary"
  defp quality_class(6), do: "badge-warning"
  defp quality_class(7), do: "badge-accent"
  defp quality_class(_), do: ""

  defp pct(rate) when is_number(rate), do: "#{Float.round(min(rate, 1.0) * 100.0, 2)}%"
  defp pct(_), do: "-"

  # A per-kill rate (can exceed 100%: a boss drops several items).
  defp per_kill(rate) when is_number(rate), do: "#{Float.round(rate * 100.0, 2)}%"

  defp how({:mail, how}), do: "#{how} (mailed: bags full)"
  defp how(how), do: to_string(how)
end
