defmodule BezgelorWorld.Warplots.Commands do
  @moduledoc """
  GM chat commands for warplots, `/c warplot ...`:

    * `/c warplot` - to your warparty's warplot (as the Recall menu's Warplot, without its cast and cooldown)
    * `/c warplot leave` - out of it, to the place you entered from
    * `/c warplot info` - your warparty, its warplot and its plugs
    * `/c warplot create <name>` - a warparty of your own (no level, fee or registrar)
    * `/c warplot disband` - dissolve your warparty
    * `/c warplot coins <n>` - give your warparty War Coins (or take, negative)
    * `/c warplot tokens` - the boss tokens there are, and how many your warparty has
    * `/c warplot token <item> [n]` - put boss tokens in your warparty's bank
    * `/c warplot plugs [text]` - the plugs a warplot takes, by name, with their plot type and price
    * `/c warplot plug <plot 1-8> <plugItemId>` - place a plug for free (in your warplot)
    * `/c warplot unplug <plot 1-8>` - remove one
    * `/c warplot queue` - is the queue for battles open?
    * `/c warplot queue open|closed` - open or close it on this server, until it restarts (`WARPLOT_BATTLES` sets it at the
      start). Who is in it already stays in it

  A battle for one or two testers:

    * `/c warplot battle [fast] [default] [name ...]` - start one now, without a queue, a warparty or a minimum of
      players. You and your group are Red, the named online characters Blue; each side plays with the plugs of the
      warplot of its first player's warparty, or with a default set when it has none (`default`: both sides do). It does
      not end because a side is empty. `fast`: 10 seconds of preparation and respawn wave, twenty times the Nano-Paks,
      buildings with a twentieth of their health, guards with a quarter of it, half as many, dealing a tenth
    * `/c warplot score` - Energy, Nano-Paks, nodes, generators and plugs of both sides
    * `/c warplot node <1-5>` - use a node, wherever you are
    * `/c warplot paks <n>` - Nano-Paks for your team
    * `/c warplot use <plot>` - the ability of your team's plug on a plot, at your target or where you stand
    * `/c warplot upgrade [plot]`, `/c warplot repair [plot]` - one of your plugs (no plot: the building you target)
    * `/c warplot boss <item>` - summon the boss of a token (as `/c warplot tokens` lists them), without one
    * `/c warplot hit <plot | north | south> [percent]` - damage a building of the other side (100: destroy it)
    * `/c warplot drain <percent>` - take a share of the other side's Energy

  `use`, `upgrade` and `repair` cost Nano-Paks as their spells do. `/c matching close` ends the battle.

  Run in the player's connection; return `{packets, state}` (encoded).
  """

  alias BezgelorData.Housing, as: HousingData
  alias BezgelorData.Warplots, as: Data
  alias BezgelorDb.Housing, as: HousingDb
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Guild.Bank
  alias BezgelorWorld.Guild.Manager, as: Guilds
  alias BezgelorWorld.Group
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Matching
  alias BezgelorWorld.Pvp.Rules, as: PvpRules
  alias BezgelorWorld.Scripts.WarplotBattle
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.{Housing, Instances, Warplots, WorldManager}
  alias BezgelorWorld.Warplots.{Rules, Tokens}

  require Logger

  @usage "Usage: /c warplot [leave | info | create <name> | disband | coins <n> | tokens | token <item> [n] | plugs [text] | plug <plot> <plug> | " <>
           "unplug <plot> | queue [open|closed] | battle [fast] [default] [name ...] | score | node <1-5> | paks <n> | use <plot> | upgrade [plot] | " <>
           "repair [plot] | boss <item> | hit <plot|north|south> [percent] | drain <percent>]"

  # `/c warplot battle fast`: `Matching.Pvp` reads the times, `Scripts.WarplotBattle` the rest.
  @fast_times [prep_ms: 10_000, wave_ms: 10_000]
  @fast %{
    rules: %{node_paks: 20.0},
    structures: 0.05,
    guards: 0.25,
    guard_damage: 0.1,
    posted: 0.5
  }

  # A chat answer lists this many plugs at most.
  @listed 25

  @doc "Run `/c warplot <args>`."
  @spec run([String.t()], map()) :: {list(), map()}
  def run([], state), do: Warplots.enter(state, :gm)

  def run(["leave"], state) do
    case Instances.exit_instance(state, :gm) do
      {:ok, packets, state} -> {packets, state}
      {{:error, reason}, packets, state} -> {packets ++ system("Can't leave: #{reason}."), state}
    end
  end

  def run(["info"], state) do
    with_warparty(state, fn guild ->
      plugs =
        case BezgelorDb.Warplots.get_by_guild(guild.id) do
          nil -> "no warplot yet (/c warplot makes it)"
          r -> "warplot #{r.id}: " <> plugs(HousingDb.load(r.id))
        end

      "#{guild.name} (warparty #{guild.id}, #{length(guild.members)} members), #{plugs}"
    end)
  end

  def run(["create" | [_ | _] = words], state) do
    name = Enum.join(words, " ")
    character = state.session_data[:character]
    Logger.info("[Warplot] #{character.name}: warparty #{inspect(name)} by command")

    Guilds.register(character.id, %{
      type: Warplots.guild_type(),
      name: name,
      master_title: "Warlord",
      council_title: "Officer",
      member_title: "Soldier",
      standard: nil,
      alternate_cost: false,
      fee: 0
    })

    {system("Registering the warparty #{name}..."), state}
  end

  def run(["disband"], state) do
    with_warparty(state, fn guild ->
      case Guilds.admin_disband(guild.id, "gm") do
        :ok -> "Disbanded #{guild.name}."
        {:error, reason} -> "Refused: #{reason}"
      end
    end)
  end

  def run(["coins", n], state) do
    with_warparty(state, fn guild ->
      with {amount, ""} <- Integer.parse(n),
           {:ok, total} <- Warplots.add_war_coins(guild.id, amount) do
        "#{guild.name} has #{total} War Coins."
      else
        {:error, reason} -> "Refused: #{reason}"
        _ -> @usage
      end
    end)
  end

  def run(["tokens"], state) do
    with_warparty(state, fn guild ->
      held = Map.new(Tokens.held(guild.id))

      Enum.map_join(
        Data.boss_tokens(),
        "; ",
        &"#{item_name(&1.item_id)} (#{&1.item_id}): #{Map.get(held, &1.item_id, 0)}"
      )
    end)
  end

  def run(["token", item], state), do: run(["token", item, "1"], state)

  def run(["token", item, n], state) do
    with_warparty(state, fn guild ->
      with {item_id, ""} <- Integer.parse(item),
           {count, ""} when count in 1..100 <- Integer.parse(n),
           %{} <- Data.token_of_item(item_id) || {:error, :no_such_token},
           :ok <- Bank.admin(guild.id, {:give, 0, item_id, count}, "gm") do
        "Put #{count} x #{item_name(item_id)} in the bank of #{guild.name}."
      else
        {:error, reason} -> "Refused: #{reason}"
        _ -> @usage
      end
    end)
  end

  def run(["plugs" | words], state) do
    text = words |> Enum.join(" ") |> String.downcase()

    lines =
      for plug <- Data.plugs(),
          name = HousingData.name(plug),
          String.contains?(String.downcase(name), text),
          do: "#{plug.id} #{name} (plot type #{plug.housingPlotTypeId}, #{price(plug)} War Coins)"

    {shown, more} = Enum.split(lines, @listed)
    more = if more == [], do: [], else: ["... and #{length(more)} more: /c warplot plugs <text>"]

    {Enum.flat_map(
       if(shown == [], do: ["No plug is called that."], else: shown ++ more),
       &system/1
     ), state}
  end

  def run(["plug", plot, plug], state) do
    with {index, ""} <- Integer.parse(plot),
         {plug_id, ""} <- Integer.parse(plug),
         %{} = row <- HousingData.plug(plug_id) || {:error, "There is no plug #{plug_id}."},
         {:ok, request} <- plug_request(state, index) do
      Housing.zone_request(
        state.session_data,
        {:plug, Map.merge(request, %{plug_item_id: plug_id, operation: 1})}
      )

      {system("Placing #{HousingData.name(row)} (#{plug_id}) on plot #{index}."), state}
    else
      {:error, text} -> {system(text), state}
      _ -> {system(@usage), state}
    end
  end

  def run(["unplug", plot], state) do
    with {index, ""} <- Integer.parse(plot),
         {:ok, request} <- plug_request(state, index) do
      Housing.zone_request(
        state.session_data,
        {:plug, Map.merge(request, %{plug_item_id: 0, operation: 2})}
      )

      {system("Removing the plug of plot #{index}."), state}
    else
      {:error, text} -> {system(text), state}
      _ -> {system(@usage), state}
    end
  end

  def run(["queue"], state), do: {system(queue_status()), state}

  def run(["queue", word], state) when word in ["open", "closed"] do
    Application.put_env(:bezgelor_world, :warplot_battles, word == "open")
    Logger.info("[Warplot] GM #{state.session_data[:character].name} set the battles' queue to #{word}")
    {system(queue_status()), state}
  end

  def run(["battle" | args], state) do
    {options, words} = Enum.split_with(args, &(&1 in ["fast", "default"]))
    # (A name can be two words: all of them are one character's first.)
    whole = Enum.join(words, " ")

    names =
      if length(words) > 1 and WorldManager.find_session_by_name(whole) != nil,
        do: [whole],
        else: words

    {found, missing} =
      names
      |> Enum.map(&{&1, WorldManager.find_session_by_name(&1)})
      |> Enum.split_with(&match?({_, {_, _}}, &1))

    me = state.session_data[:character].id

    group =
      case Group.Manager.group_info(me) do
        %{members: members} -> Enum.map(members, & &1.cid)
        _ -> [me]
      end

    blue = for {_name, {_account, %{character_id: cid}}} <- found, cid != me, uniq: true, do: cid
    red = [me | group -- [me | blue]]

    case {missing, Data.missing() == [] && battle_map()} do
      {[_ | _], _} ->
        {system("Not online: #{Enum.map_join(missing, ", ", &elem(&1, 0))}."), state}

      {_, false} ->
        {system(queue_status()), state}

      {_, nil} ->
        {system("There is no warplot battle map."), state}

      {_, map} ->
        {system(start_battle(map, red, blue, options)), state}
    end
  end

  def run(["score"], state), do: ask(state, :score)
  def run(["paks", n], state), do: with_number(state, n, &{:paks, &1})
  def run(["node", id], state), do: with_number(state, id, &if(&1 in 1..5, do: {:node, &1}))
  def run(["use", plot], state), do: with_number(state, plot, &{:ability, &1})
  def run(["upgrade"], state), do: ask(state, {:upgrade, nil})
  def run(["upgrade", plot], state), do: with_number(state, plot, &{:upgrade, &1})
  def run(["repair"], state), do: ask(state, {:repair, nil})
  def run(["repair", plot], state), do: with_number(state, plot, &{:repair, &1})

  def run(["drain", percent], state),
    do: with_number(state, percent, &if(&1 in 1..100, do: {:drain, &1 / 100}))

  def run(["hit", what], state), do: run(["hit", what, "100"], state)

  def run(["hit", "north", percent], state),
    do: with_number(state, percent, &{:strike, :north, &1})

  def run(["hit", "south", percent], state),
    do: with_number(state, percent, &{:strike, :south, &1})

  def run(["hit", plot, percent], state) do
    case Integer.parse(plot) do
      {index, ""} -> with_number(state, percent, &{:strike, index, &1})
      _ -> {system(@usage), state}
    end
  end

  def run(["boss", item], state) do
    with_number(state, item, fn id -> if token = Data.token_of_item(id), do: {:token, token} end)
  end

  def run(_args, state), do: {system(@usage), state}

  defp queue_status do
    case Warplots.battles() do
      :open ->
        "The queue for warplot battles is open."

      :closed ->
        "The queue for warplot battles is closed (/c warplot queue open, or WARPLOT_BATTLES=on at the start)."

      {:missing, files} ->
        "There are no warplot battles without #{Enum.join(files, ", ")}: extract the client's tables again."
    end
  end

  defp start_battle(map, red, blue, options) do
    teams = Map.merge(Map.new(red, &{&1, 0}), Map.new(blue, &{&1, 1}))

    warplot =
      if("fast" in options, do: @fast, else: %{}) |> Map.put(:default, "default" in options)

    opts =
      [
        teams: teams,
        warparties: %{0 => warparty_id(hd(red)), 1 => warparty_id(List.first(blue))},
        no_forfeit: true,
        warplot: warplot
      ] ++ if("fast" in options, do: fast_times(), else: [])

    Logger.info(
      "[Warplot] GM #{hd(red)} starts a battle: #{inspect(red)} against #{inspect(blue)} (#{Enum.join(options, " ")})"
    )

    case Matching.Manager.force_match(red ++ blue, map, opts) do
      :ok -> "Battle started: #{length(red)} Red against #{length(blue)} Blue."
      {:error, reason} -> "Can't start a battle: #{inspect(reason)}"
    end
  end

  # (Never longer than the server's own times: `Pvp.Rules.prep_ms/1`.)
  defp fast_times do
    map = Matching.Data.map(battle_map())
    own = [prep_ms: PvpRules.prep_ms(map), wave_ms: PvpRules.wave_ms(map)]
    Keyword.merge(@fast_times, own, fn _key, fast, ms -> min(fast, ms) end)
  end

  defp battle_map do
    Enum.find_value(Matching.Data.maps(), &if(Matching.Rules.warplot?(&1.match_type), do: &1.id))
  end

  defp warparty_id(nil), do: nil
  defp warparty_id(cid), do: (guild = Warplots.warparty(cid)) && guild.id

  defp with_number(state, text, fun) do
    with {n, ""} <- Integer.parse(text), request when request != nil <- fun.(n) do
      ask(state, request)
    else
      _ -> {system(@usage), state}
    end
  end

  # Ask the battle the player is in (`Scripts.WarplotBattle`).
  defp ask(state, request) do
    session = state.session_data

    with true <-
           session[:world_id] == Data.battle_world() ||
             {:error, "You are not in a warplot battle: /c warplot battle"},
         guid when is_integer(guid) <-
           session[:entity_guid] || {:error, "You are not in the world."} do
      case Instance.warplot_request({session[:world_id], session[:instance_id]}, guid, request) do
        :ok -> {system("Done."), state}
        {:ok, text} -> {system(text), state}
        {:error, reason} -> {system(WarplotBattle.refusal(reason)), state}
      end
    else
      {:error, text} -> {system(text), state}
    end
  end

  # A plug request for plot `index` of the player's own warplot, which it must stand in.
  defp plug_request(state, index) do
    with %{id: guild_id} <-
           Warplots.warparty(state.session_data[:character].id) ||
             {:error, "You have no warparty."},
         true <-
           state.session_data[:world_id] == Warplots.world_id() ||
             {:error, "Go to your warplot first: /c warplot"},
         %{id: id} <-
           BezgelorDb.Warplots.get_by_guild(guild_id) || {:error, "Your warparty has no warplot."},
         %{plot_info_id: info} <-
           Enum.find(HousingDb.load(id).plots, &(&1.index == index)) ||
             {:error, "There is no plot #{index}."} do
      {:ok,
       %{
         residence: {BezgelorCore.Realm.id(), id},
         plot_info_id: info,
         plug_facing: Rules.facing(),
         free: true
       }}
    end
  end

  defp item_name(id), do: BezgelorWorld.Loot.Inspect.item_name(id)

  defp price(plug), do: plug |> Plugs.cost() |> Rules.war_coins() |> elem(0)

  # The answer of `fun.(warparty)`, for a player who is in one.
  defp with_warparty(state, fun) do
    case Warplots.warparty(state.session_data[:character].id) do
      nil -> {system("You have no warparty (/c warplot create <name> makes one)."), state}
      guild -> {system(fun.(guild)), state}
    end
  end

  defp plugs(%{plots: plots}) do
    Enum.map_join(plots, "; ", fn
      %{index: index, plug_item_id: 0} ->
        "#{index} empty"

      %{index: index, plug_item_id: id} ->
        "#{index} #{HousingData.name(HousingData.plug(id))} (#{id})"
    end)
  end

  # (One message a line.)
  defp system(text),
    do: for(line <- String.split(text, "\n"), do: Housing.encode(ServerChat.system(line)))
end
