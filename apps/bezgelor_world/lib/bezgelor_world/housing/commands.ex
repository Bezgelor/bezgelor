defmodule BezgelorWorld.Housing.Commands do
  @moduledoc """
  GM chat commands for housing (NexusForever `HouseCommandCategory`: `house
  teleport`, `house decor add`, `house decor lookup`, and more), `/c house ...`:

    * `/c house` / `/c house home` - to your residence (created if you have none)
    * `/c house visit <name>` - to a player's residence, whatever its privacy
    * `/c house leave` - out of housing, back where you came from
    * `/c house info` - your residence: id, name, privacy, decor, neighbours
    * `/c house decor add <decorInfoId> [count]` - decor into your crate
    * `/c house decor lookup <text>` - HousingDecorInfo ids by name
    * `/c house privacy public|neighbours|roommates|private`
    * `/c house plug <plotIndex> <plugItemId> [facing 0-3]` - place a plug (in your residence)
    * `/c house unplug <plotIndex>` - remove a plug (in your residence)
    * `/c house decay <plotIndex> [seconds]` - a plug's upkeep runs out in `seconds` (default now)
    * `/c house here` - your position (to place a plot's harvest anchor), and the plot anchors
    * `/c house wish` - your character may make another wish at a Wishing Well today (`Housing.Wishes`)
    * `/c house neighbour <name> [roommate]` - make someone your neighbour at once
    * `/c house reset [keep]` - reset your residence (keep: crate the decor instead of deleting it)

  Run in the player's connection; return `{packets, state}` (encoded).
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.Rules

  require Logger

  @usage "Usage: /c house [home] | visit <name> | leave | info | decor add <id> [count] | decor lookup <text> | " <>
           "privacy public|neighbours|roommates|private | plug <plot> <plug> [facing] | unplug <plot> | " <>
           "decay <plot> [seconds] | here | wish | " <>
           "neighbour <name> [roommate] | reset [keep]"

  @privacy %{"public" => 0, "neighbours" => 1, "neighbors" => 1, "roommates" => 2, "private" => 3}

  @doc "Run `/c house <args>`."
  @spec run([String.t()], map()) :: {list(), map()}
  def run([], state), do: run(["home"], state)

  def run(["home"], state) do
    log(state, "home")
    teleported(Housing.enter(state, :own, :gm), "your residence")
  end

  # (A character's name may be of two words, here as in `neighbour`.)
  def run(["visit" | [_ | _] = words], state) do
    name = Enum.join(words, " ")
    log(state, "visit #{name}")

    case Db.by_owner_name(name) do
      nil -> reply(state, "#{name} has no residence.")
      r -> teleported(Housing.enter(state, r, :gm), "#{name}'s residence")
    end
  end

  def run(["leave"], state) do
    case BezgelorWorld.Instances.exit_instance(state, :gm) do
      {:ok, packets, state} -> {packets, state}
      {{:error, reason}, packets, state} -> {packets ++ system("Can't leave: #{reason}."), state}
    end
  end

  def run(["info"], state) do
    character = state.session_data[:character]

    case Housing.residence_of(character.id) do
      nil ->
        reply(
          state,
          "You have no residence (level #{Housing.min_level()} gives one; /c house makes one now)."
        )

      r ->
        counts = Db.decor_counts(r.id)

        neighbours =
          Db.neighbours(r.id)
          |> Enum.map_join(", ", &"#{&1.name}#{if &1.permission == 1, do: " (roommate)"}")

        running = if Housing.zone(r.id), do: "loaded", else: "not loaded"

        reply(
          state,
          "Residence #{r.id} \"#{r.name}\" (#{running}): privacy #{privacy_name(r.privacy_level)}, " <>
            "#{counts.placed} placed, #{counts.crated} crated. Neighbours: #{if neighbours == "", do: "none", else: neighbours}."
        )
    end
  end

  def run(["decor", "add", id | rest], state) do
    character = state.session_data[:character]

    with {decor_id, ""} <- Integer.parse(id),
         count = rest |> List.first() |> int() || 1,
         true <- count in 1..100 || {:error, "Count must be 1-100."},
         {:ok, r} <- Housing.ensure_residence(character),
         {:ok, n} <- Housing.add_decor(r.id, decor_id, count, :gm, character.id) do
      log(state, "decor add #{decor_id} x#{count}")
      reply(state, "#{n} x #{Data.name(Data.decor(decor_id))} (#{decor_id}) added to your crate.")
    else
      {:error, text} when is_binary(text) -> reply(state, text)
      {:error, reason} -> reply(state, "Can't add decor: #{reason}.")
      _ -> reply(state, @usage)
    end
  end

  def run(["decor", "lookup" | words], state) when words != [] do
    text = words |> Enum.join(" ") |> String.downcase()

    found =
      Data.decor_list()
      |> Stream.map(&{&1.id, Data.name(&1)})
      |> Stream.filter(fn {_id, name} -> String.contains?(String.downcase(name), text) end)
      |> Enum.take(15)

    case found do
      [] -> reply(state, "No decor matches \"#{text}\".")
      list -> reply(state, Enum.map_join(list, "; ", fn {id, name} -> "(#{id}) #{name}" end))
    end
  end

  def run(["privacy", level], state) do
    case Map.fetch(@privacy, level) do
      {:ok, value} ->
        log(state, "privacy #{level}")

        {Enum.map(Housing.set_privacy(state.session_data, value), &Housing.encode/1) ++
           system("Privacy: #{level}."), state}

      :error ->
        reply(state, @usage)
    end
  end

  def run(["plug", plot, plug | rest], state) do
    with {index, ""} <- Integer.parse(plot),
         {plug_id, ""} <- Integer.parse(plug),
         {:ok, r, plot_info_id} <- own_plot(state, index) do
      facing = rest |> List.first() |> int() || 2
      log(state, "plug #{index} #{plug_id}")

      Housing.zone_request(state.session_data, {
        :plug,
        %{
          residence: {BezgelorCore.Realm.id(), r.id},
          plot_info_id: plot_info_id,
          plug_item_id: plug_id,
          plug_facing: facing,
          operation: 1,
          free: true
        }
      })

      reply(state, "Placing #{Data.name(Data.plug(plug_id))} (#{plug_id}) on plot #{index}.")
    else
      {:error, text} -> reply(state, text)
      _ -> reply(state, @usage)
    end
  end

  def run(["unplug", plot], state) do
    with {index, ""} <- Integer.parse(plot),
         {:ok, r, plot_info_id} <- own_plot(state, index) do
      log(state, "unplug #{index}")

      Housing.zone_request(state.session_data, {
        :plug,
        %{
          residence: {BezgelorCore.Realm.id(), r.id},
          plot_info_id: plot_info_id,
          plug_item_id: 0,
          plug_facing: 4,
          operation: 2,
          free: true
        }
      })

      reply(state, "Removing the plug of plot #{index}.")
    else
      {:error, text} -> reply(state, text)
      _ -> reply(state, @usage)
    end
  end

  def run(["decay", plot | rest], state) do
    with {index, ""} <- Integer.parse(plot),
         {:ok, _r, _plot_info_id} <- own_plot(state, index) do
      seconds = rest |> List.first() |> int() || 0
      log(state, "decay #{index} #{seconds}")
      Housing.zone_request(state.session_data, {:admin_upkeep, index, seconds})
      reply(state, "Plot #{index}'s plug runs out of upkeep in #{seconds} s.")
    else
      {:error, text} -> reply(state, text)
      _ -> reply(state, @usage)
    end
  end

  # Where the player stands, and where each plot's harvest ring is drawn around (the designed
  # anchors, or a configured override): to check the nodes against the real plots.
  def run(["here"], state) do
    session = state.session_data
    character = session[:character]
    residence = Housing.residence_of(character.id)

    position =
      with world when is_integer(world) <- session[:world_id],
           guid when is_integer(guid) <- session[:entity_guid],
           %{position: position} <- BezgelorWorld.Zone.Instance.get_entity({world, session[:instance_id] || 1}, guid) do
        position
      else
        _ -> nil
      end

    anchors =
      if residence do
        entrance = Data.entrance(residence.property_info_id)

        for plot <- Data.plots_for_property(residence.property_info_id) do
          {x, y, z} = BezgelorWorld.Housing.Plugs.anchor(residence.property_info_id, plot.housingPropertyPlotIndex, entrance)
          "plot #{plot.housingPropertyPlotIndex}: (#{Float.round(x * 1.0, 1)}, #{Float.round(y * 1.0, 1)}, #{Float.round(z * 1.0, 1)})"
        end
      else
        []
      end

    here =
      case position do
        {x, y, z} -> "You are at (#{Float.round(x * 1.0, 1)}, #{Float.round(y * 1.0, 1)}, #{Float.round(z * 1.0, 1)})."
        _ -> "Your position isn't known."
      end

    log(state, "here")
    {Enum.flat_map([here | anchors], &system/1), state}
  end

  # One wish a day at a Wishing Well: to try its outcomes again.
  def run(["wish"], state) do
    character = state.session_data[:character]
    log(state, "wish")
    BezgelorWorld.Housing.Wishes.forget(character.id)
    reply(state, "You may make another wish at a Wishing Well today.")
  end

  def run([command | [_ | _] = words], state) when command in ["neighbour", "neighbor"] do
    case Enum.split(words, -1) do
      {[_ | _] = name, ["roommate"]} -> neighbour(state, Enum.join(name, " "), ["roommate"])
      _ -> neighbour(state, Enum.join(words, " "), [])
    end
  end

  def run(["reset" | rest], state) do
    character = state.session_data[:character]
    opts = [keep_decor: rest == ["keep"]]

    case Housing.residence_of(character.id) do
      nil ->
        reply(state, "You have no residence.")

      r ->
        log(state, "reset #{inspect(opts)}")

        result =
          case Housing.call_zone(r.id, {:reset, opts}) do
            {:error, :not_running} -> Housing.reset_rows(r.id, character.name, opts)
            other -> other
          end

        reply(
          state,
          if(result == :ok,
            do: "Your residence was reset.",
            else: "Reset failed: #{inspect(result)}"
          )
        )
    end
  end

  def run(_args, state), do: reply(state, @usage)

  defp neighbour(state, name, rest) do
    character = state.session_data[:character]

    with {:ok, own} <- Housing.ensure_residence(character),
         %{} = target <-
           BezgelorDb.Characters.get_character_by_name(name) ||
             {:error, "No character named #{name}."},
         {:ok, theirs} <- Housing.ensure_residence(target),
         :ok <- Db.link(own.id, character.id, theirs.id, target.id),
         :ok <-
           Db.put_neighbour(
             own.id,
             target.id,
             if(rest == ["roommate"], do: Rules.roommate(), else: 0)
           ) do
      log(state, "neighbour #{name} #{inspect(rest)}")
      for rid <- [own.id, theirs.id], do: Housing.call_zone(rid, :neighbours_changed)

      reply(
        state,
        "#{target.name} is now your #{if rest == ["roommate"], do: "roommate", else: "neighbour"} (relog to see the list)."
      )
    else
      {:error, text} when is_binary(text) -> reply(state, text)
      other -> reply(state, "Can't: #{inspect(other)}")
    end
  end

  defp own_plot(state, index) do
    character = state.session_data[:character]

    with %{} = r <- Housing.residence_of(character.id) || {:error, "You have no residence."},
         plots = Data.plots_for_property(r.property_info_id),
         %{id: plot_info_id} <-
           Enum.find(plots, &(&1.housingPropertyPlotIndex == index)) ||
             {:error, "No plot #{index}."} do
      {:ok, r, plot_info_id}
    end
  end

  defp privacy_name(level),
    do: Enum.find_value(@privacy, "#{level}", fn {name, v} -> if v == level, do: name end)

  defp teleported({packets, state}, what) do
    packets = Enum.map(packets, &encoded/1)

    if state.session_data[:pending_teleport],
      do: {packets, state},
      else: {packets ++ system("Could not go to #{what}."), state}
  end

  defp encoded({opcode, payload} = p) when is_atom(opcode) and is_binary(payload), do: p
  defp encoded(packet), do: Housing.encode(packet)

  defp int(nil), do: nil

  defp int(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp log(state, what),
    do: Logger.info("[Housing] GM #{state.session_data[:character_name]}: /c house #{what}")

  defp reply(state, text), do: {system(text), state}
  defp system(text), do: [Housing.encode(ServerChat.system(text))]
end
