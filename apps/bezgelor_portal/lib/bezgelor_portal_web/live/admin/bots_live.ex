defmodule BezgelorPortalWeb.Admin.BotsLive do
  @moduledoc """
  Admin LiveView for player bots (`BezgelorBots`, docs/design/bot-link.md): the switch that sends them all home, who is
  in the world, for whom and what each does, the connected programs, how it runs, and the tokens that work, with a
  button to revoke each. Every action is audit logged. Refreshes every 5 s.
  """
  use BezgelorPortalWeb, :live_view

  alias Bezgelor.Events.BotStats
  alias BezgelorDb.{Authorization, Bots, BotTokens}
  alias BezgelorPortal.GameData
  alias BezgelorPortalWeb.StreamCharts

  @shown 200

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      :timer.send_interval(5_000, :refresh)
      :timer.send_interval(60_000, :history)
    end

    {:ok, socket |> assign(page_title: "Player Bots", selected: nil, span: "hour") |> refresh() |> history(),
     layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}
  def handle_info(:history, socket), do: {:noreply, history(socket)}

  # What changes by the minute: the server's samples, and what bots did in the last 24 hours.
  defp history(socket) do
    bots = Bots.list_all(BezgelorCore.Realm.id())
    stats = BotStats.summary(Enum.map(bots, & &1.character_id), DateTime.add(DateTime.utc_now(), -86_400), :hour)

    owners =
      bots
      |> Enum.group_by(& &1.owner_account_id, &stats.bots[&1.character_id].kills)
      |> Enum.map(fn {owner, kills} -> {"Account #{owner}", Enum.sum(kills)} end)
      |> Enum.filter(&(elem(&1, 1) > 0))
      |> Enum.sort_by(&{-elem(&1, 1), &1})
      |> Enum.take(10)

    assign(socket, stats: stats, top_owners: owners, runtime: BezgelorBots.runtime())
  end

  # An hour by the minute, or a day by the quarter of an hour.
  defp samples(%{samples: samples}, "hour"), do: samples |> Enum.take(-60) |> Enum.chunk_every(1)
  defp samples(%{samples: samples}, _day), do: Enum.chunk_every(samples, 15)

  defp points(runtime, span, value) do
    for chunk <- samples(runtime, span) do
      values = Enum.map(chunk, value)
      mean = if match?([_], values), do: hd(values), else: Enum.sum(values) / length(values)
      {Calendar.strftime(hd(chunk).at, "%H:%M UTC"), mean}
    end
  end

  defp kills(stats), do: for(s <- stats.series, do: {Calendar.strftime(s.at, "%H:00 UTC"), s.kills})
  defp total(stats, field), do: stats.bots |> Enum.map(fn {_, b} -> b[field] end) |> Enum.sum()

  defp refresh(socket) do
    status = BezgelorBots.status()
    online = if status, do: Enum.sort_by(status.online, & &1.name), else: []
    selected = socket.assigns.selected

    assign(socket,
      status: status,
      online: Enum.take(online, @shown),
      tiers: Enum.frequencies_by(online, & &1.tier),
      worlds: worlds(online),
      levels: levels(online),
      count: length(online),
      owners: online |> Enum.uniq_by(& &1.owner) |> length(),
      tokens: BotTokens.list_active(BezgelorCore.Realm.id()),
      programs: Enum.sort_by(BezgelorBots.programs(), & &1.since, DateTime),
      bots_of: Enum.frequencies_by(online, & &1.token),
      detail: selected && BezgelorBots.bot(selected)
    )
  end

  # Where the bots are and how far they have come, most first and by level, for all of them and not the shown ones.
  defp worlds(online) do
    online
    |> Enum.reject(&is_nil(&1.world))
    |> Enum.frequencies_by(& &1.world)
    |> Enum.sort_by(fn {world, n} -> {-n, world} end)
    |> Enum.map(fn {world, n} -> {GameData.world_name(world), n} end)
  end

  defp levels(online) do
    online
    |> Enum.frequencies_by(&div(&1.level, 10))
    |> Enum.sort()
    |> Enum.map(fn
      {5, n} -> {"Level 50", n}
      {ten, n} -> {"Level #{max(ten * 10, 1)} to #{ten * 10 + 9}", n}
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div class="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 class="text-2xl font-bold">Player Bots</h1>
          <p class="text-base-content/70">
            Characters played by programs over Bot Link. Everybody sees [bot] after their names.
          </p>
        </div>
        <button
          :if={@status && @status.on}
          id="switch-off"
          type="button"
          class="btn btn-error"
          phx-click="switch"
          phx-value-to="off"
          data-confirm="Log every bot out now, and let none in until switched on again?"
        >
          Switch all bots off
        </button>
        <button
          :if={@status && !@status.on}
          id="switch-on"
          type="button"
          class="btn btn-primary"
          phx-click="switch"
          phx-value-to="on"
        >
          Let bots in again
        </button>
      </div>

      <div :if={@status == nil} id="no-bots" class="alert">
        This server runs without bots (BOTS is not on in its settings).
      </div>

      <div :if={@status && !@status.on} id="switched-off" class="alert alert-warning">
        Bots are switched off until somebody lets them in again, or the server restarts.
      </div>

      <div :if={@status} class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">In the world</h2>
          <p id="counts">
            {@count} of {@status.limits.total} bots, of {@owners} {if @owners == 1, do: "owner", else: "owners"}; {@status.waiting} wait to enter.
            Near people: {@tiers["hot"] || 0}, awake alone: {@tiers["warm"] || 0}, parked: {@tiers[
              "parked"
            ] || 0}.
          </p>
          <p :if={@count > length(@online)} class="text-sm text-base-content/70">
            The first {length(@online)} by name are shown.
          </p>
          <div :if={@online != []} class="overflow-x-auto">
            <table id="online-bots" class="table table-sm">
              <thead>
                <tr>
                  <th>Bot</th>
                  <th>Owner</th>
                  <th>Level</th>
                  <th>World</th>
                  <th>Doing</th>
                  <th>Its program says</th>
                  <th>For</th>
                  <th>Activity</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={bot <- @online}>
                  <td>
                    <a href={"/admin/characters/#{bot.character_id}"} class="link link-hover">
                      {bot.name}
                    </a>
                  </td>
                  <td>
                    <a href={"/admin/users/#{bot.owner}"} class="link link-hover">
                      Account {bot.owner}
                    </a>
                  </td>
                  <td>{bot.level}</td>
                  <td>{if bot.world, do: GameData.world_name(bot.world)}</td>
                  <td>{bot.doing}</td>
                  <td class="max-w-xs truncate" title={bot.note}>{bot.note}</td>
                  <td>{GameData.format_play_time(bot.online_s)}</td>
                  <td><span class="badge badge-sm">{bot.tier}</span></td>
                  <td class="text-right">
                    <button
                      type="button"
                      class="btn btn-ghost btn-xs"
                      phx-click="show"
                      phx-value-id={bot.character_id}
                    >
                      Details
                    </button>
                    <button
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="log_out"
                      phx-value-id={bot.character_id}
                    >
                      Log out
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div :if={@count > 0} id="population" class="grid grid-cols-1 xl:grid-cols-2 gap-4">
        <StreamCharts.bars id="bots-by-world" title="Bots by world" rows={@worlds} />
        <StreamCharts.bars id="bots-by-level" title="Bots by level" rows={@levels} />
      </div>

      <div :if={@detail} id="bot-detail" class="card bg-base-100 shadow">
        <div class="card-body">
          <div class="flex justify-between">
            <h2 class="card-title">{@detail.self.name}</h2>
            <button type="button" class="btn btn-ghost btn-sm" phx-click="hide">Close</button>
          </div>
          <p>
            Level {@detail.self.level} {@detail.self.class}, {health(@detail.self)}, at {position(
              @detail.self.pos
            )} in {GameData.world_name(@detail.self.world)}.
            In the world for {div(@detail.online_s, 60)} min; its program is {if @detail.attached,
              do: "connected",
              else: "gone"}.
          </p>
          <h3 class="font-semibold">What its program says it is doing</h3>
          <p :if={@detail.traces == []} class="text-base-content/50">Nothing</p>
          <ul :if={@detail.traces != []} id="traces" class="text-sm font-mono">
            <li :for={line <- @detail.traces}>{line}</li>
          </ul>
        </div>
      </div>

      <div :if={@status} class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Connected programs</h2>
          <p :if={@programs == []} class="text-base-content/50">None</p>
          <div :if={@programs != []} class="overflow-x-auto">
            <table id="programs" class="table table-sm">
              <thead>
                <tr>
                  <th>Calls itself</th>
                  <th>Token</th>
                  <th>Owner</th>
                  <th>Since</th>
                  <th>Bots in the world</th>
                  <th title="Lately, over all its bots">Messages a second</th>
                  <th title="Messages the server could not use, since it signed in">Errors</th>
                  <th title="How long it took to answer the last ping">Answers in</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={program <- @programs}>
                  <td>{program.client || "nothing"}</td>
                  <td>{token_name(@tokens, program.token)}</td>
                  <td>
                    <a href={"/admin/users/#{program.owner}"} class="link link-hover">Account {program.owner}</a>
                  </td>
                  <td>{time(program.since)}</td>
                  <td>{@bots_of[program.token] || 0}</td>
                  <td>{program.per_s || "-"}</td>
                  <td>{program.errors || "-"}</td>
                  <td>{if program.latency_ms, do: "#{program.latency_ms} ms", else: "-"}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div :if={@runtime} id="runtime" class="space-y-4">
        <div class="flex flex-wrap items-end justify-between gap-3">
          <h2 class="text-xl font-semibold">How it runs</h2>
          <form method="post" id="span" phx-change="span">
            <select name="span" class="select select-bordered select-sm" aria-label="Time shown">
              <option value="hour" selected={@span == "hour"}>Last hour</option>
              <option value="day" selected={@span == "day"}>Last 24 hours</option>
            </select>
          </form>
        </div>
        <p class="text-sm text-base-content/70">A sample a minute, since the server started.</p>
        <div class="grid grid-cols-1 xl:grid-cols-2 gap-4">
          <StreamCharts.line id="chart-online" title="Bots in the world" points={points(@runtime, @span, & &1.online)} />
          <StreamCharts.line id="chart-hot" title="Bots near people" points={points(@runtime, @span, & &1.hot)} />
          <StreamCharts.line id="chart-asked" title="Requests a minute" points={points(@runtime, @span, & &1.asked)} />
          <StreamCharts.line id="chart-refused" title="Refused a minute" points={points(@runtime, @span, & &1.refused)} />
          <StreamCharts.line
            id="chart-memory"
            title="Memory of the bots"
            unit=" MB"
            points={points(@runtime, @span, fn s -> s.memory / 1_048_576 end)}
          />
          <StreamCharts.bars id="refusals" title="Why requests were refused" rows={Enum.take(@runtime.refusals, 10)} />
        </div>
      </div>

      <div id="did" class="space-y-4">
        <h2 class="text-xl font-semibold">What bots did in the last 24 hours</h2>
        <p id="did-totals">
          {total(@stats, :kills)} kills, {total(@stats, :deaths)} deaths, {total(@stats, :quests)} quests and {total(
            @stats,
            :levels
          )} levels, by {map_size(@stats.bots)} bots.
        </p>
        <div class="grid grid-cols-1 xl:grid-cols-2 gap-4">
          <StreamCharts.line id="chart-kills" title="Kills per hour" points={kills(@stats)} />
          <StreamCharts.bars id="top-owners" title="Kills by owner" rows={@top_owners} />
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Tokens that work</h2>
          <p :if={@tokens == []} class="text-base-content/50">None</p>
          <div :if={@tokens != []} class="overflow-x-auto">
            <table id="tokens" class="table table-sm">
              <thead>
                <tr>
                  <th>Program</th>
                  <th>Owner</th>
                  <th>Last used</th>
                  <th>Until</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={token <- @tokens}>
                  <td>{token.name}</td>
                  <td>
                    <a href={"/admin/users/#{token.account_id}"} class="link link-hover">
                      Account {token.account_id}
                    </a>
                  </td>
                  <td>{time(token.last_used_at)}</td>
                  <td>{time(token.expires_at)}</td>
                  <td class="text-right">
                    <button
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="revoke"
                      phx-value-id={token.id}
                      data-confirm={"Revoke the token #{token.name}? Its bots leave the world at once."}
                    >
                      Revoke
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("show", %{"id" => id}, socket),
    do: {:noreply, with_id(id, socket, &(socket |> assign(selected: &1) |> refresh()))}

  def handle_event("hide", _params, socket),
    do: {:noreply, socket |> assign(selected: nil) |> refresh()}

  def handle_event("switch", %{"to" => to}, socket) when to in ["on", "off"] do
    case BezgelorBots.switch(to == "on") do
      :ok ->
        log(socket, "bots.switch_#{to}", "server", nil)

        {:noreply,
         socket
         |> put_flash(
           :info,
           if(to == "on", do: "Bots may enter again", else: "Every bot is logging out")
         )
         |> refresh()}

      {:error, :not_running} ->
        {:noreply, socket |> put_flash(:error, "This server runs without bots") |> refresh()}
    end
  end

  def handle_event("span", %{"span" => span}, socket) when span in ["hour", "day"],
    do: {:noreply, assign(socket, span: span)}

  def handle_event("log_out", %{"id" => id}, socket) do
    {:noreply,
     with_id(id, socket, fn id ->
       BezgelorBots.kick(id)
       log(socket, "bots.log_out", "character", id)
       socket |> put_flash(:info, "The bot is logging out") |> refresh()
     end)}
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    {:noreply,
     with_id(id, socket, fn id ->
       case BotTokens.revoke(:any, id) do
         {:ok, token} ->
           log(socket, "bots.revoke_token", "account", token.account_id, %{token_id: id, name: token.name})

           socket |> put_flash(:info, "Token revoked") |> refresh()

         {:error, :not_found} ->
           socket |> put_flash(:error, "That token is gone already") |> refresh()
       end
     end)}
  end

  defp token_name(tokens, id), do: Enum.find_value(tokens, "Token #{id}", &(&1.id == id && &1.name))

  defp with_id(id, socket, fun) do
    case Integer.parse(id) do
      {id, ""} -> fun.(id)
      _ -> socket
    end
  end

  defp log(socket, action, type, id, details \\ %{}),
    do: Authorization.log_action(socket.assigns.current_account, action, type, id, details)

  defp health(%{dead: true}), do: "dead"
  defp health(%{hp: hp}) when is_number(hp), do: "#{round(hp * 100)}% health"
  defp health(_self), do: "health unknown"

  defp position([x, y, z]), do: "#{round(x)}, #{round(y)}, #{round(z)}"
  defp position(_), do: "an unknown place"

  defp time(nil), do: "never"
  defp time(at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end
