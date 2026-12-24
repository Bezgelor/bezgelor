defmodule BezgelorWorld.Zone.HousingMicrophone do
  @moduledoc """
  Winterfest's caroling microphone by the entrance of every residence, for "Commercial Caroling" (Dominion
  10459, Exile 10460): the step asks a player to sing at the microphones of six homes of others, and a home
  has one only where its owner bought and placed it. Ours, not retail's (docs/design/designed-values.md).

  The unit is the creature an owner's placed microphone is (Creature2 72513, `BezgelorWorld.Zone.HousingProps`),
  with the same bit of the home in the step's mask, and singing at it is credited as singing at that one is: to
  the home, once (`BezgelorWorld.Zone.PlayerQuests.residence_acted/3`), whichever of the two is used.

    * It stands while Winterfest is on (`sync/1`: as the residence loads, and in a loaded one as the event goes
      on or off, `BezgelorWorld.Zone.Instance`). It is no decor: nothing is stored, and there is nothing
      for the owner to pick up or to count.
    * Only a visitor with the step open sees it (`hidden/2`, one of the units `Zone.Instance` keeps from a
      player's view). The home's owner and everyone else find the home as it was. Once the visitor has sung in
      the home it goes. (An owner's microphone stays; by its creature row the client no longer offers it then.)
    * It stands on the landing pad every residence of world 1229 has, 6.1 m from where a visitor arrives, 9.7 m
      from the exit teleporter, 3.2 m from the pad's edge and off the way to the ramp. It is sent at its own height.

  Two homes whose ids are 32 apart share a bit (`BezgelorWorld.Quest.ResidenceSteps.bit/1`), and the client takes the
  microphones of the second for used. The one here is out of view then, and a line of chat says so (`entered/3`).
  """

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Housing.Props
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{Info, QuestLog, ResidenceSteps}
  alias BezgelorWorld.Zone.Creatures

  require Logger

  @event "winterfest"
  @creature 72_513
  @quests [10_459, 10_460]
  # The step is each quest's only objective.
  @step 0
  # On the landing pad (floor -707.93), turned to the arrival point (WorldLocation2 17419). Designed.
  @position [1575.5, -707.93, 1328.5]
  @yaw 0.332

  @same_mark "You have already sung at a home that shares its mark with this one, so the microphone here stays silent for you. Please visit another home."

  @doc "The Creature2 id of the microphone."
  @spec creature_id() :: pos_integer()
  def creature_id, do: @creature

  @doc """
  The residence zone `state` as the event wants it now: `{state, guids of the units put up}`. The players here
  who are not to see a new microphone have it among their gated units before anyone is sent it.
  """
  @spec sync(map()) :: {map(), [non_neg_integer()]}
  def sync(%{housing: %{residence: residence} = housing} = state) do
    case {LiveEvents.active?(@event), Map.get(housing, :microphone)} do
      {true, nil} ->
        put_up(state, residence)

      {false, guid} when is_integer(guid) ->
        {%{
           state
           | zone_creatures: Creatures.remove(state.zone_creatures, guid),
             housing: Map.delete(housing, :microphone)
         }, []}

      _ ->
        {state, []}
    end
  end

  def sync(state), do: {state, []}

  defp put_up(state, residence) do
    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def(residence)) do
      {{:ok, guid}, creatures} ->
        # Never aggro or be attacked: the flag the combat code honours.
        creatures =
          Creatures.update(creatures, guid, fn c ->
            Map.update(c, :script_flags, %{passive: true}, &Map.put(&1, :passive, true))
          end)

        state = %{
          state
          | zone_creatures: creatures,
            housing: Map.put(state.housing, :microphone, guid)
        }

        {%{state | player_info: Map.new(state.player_info, &gated(&1, state))}, [guid]}

      {{:error, reason}, creatures} ->
        Logger.warning(
          "[Housing] caroling microphone of residence #{residence.id} not spawned: #{inspect(reason)}"
        )

        {%{state | zone_creatures: creatures}, []}
    end
  end

  # (A player still entering has no gated units yet: `Zone.Instance` works them out.)
  defp gated({guid, %{gated_units: %MapSet{} = units, connection: connection} = info}, state) do
    hidden = hidden(state, info)
    for unit <- hidden, do: send(connection, {:hide_creature, unit})
    {guid, %{info | gated_units: MapSet.union(units, hidden)}}
  end

  defp gated(player, _state), do: player

  defp spawn_def(residence) do
    %{
      entity_type: 0,
      creature_id: @creature,
      position: @position,
      rotation: {@yaw, 0.0, 0.0},
      # On the pad, a prop 6.8 m over the terrain: the client is not to set it down on the ground.
      keep_height: true,
      area_id: 0,
      # Its own look: an owner's microphone is drawn by its decor and its unit is sent unseen (`Props.unit_display/1`).
      display_info: Props.display_info(@creature),
      outfit_info: 0,
      faction1: 0,
      faction2: 0,
      respawn_time_ms: 0,
      designed: true,
      quest_checklist_idx: ResidenceSteps.bit(residence.id),
      housing: %{residence_id: residence.id, kind: :event_microphone}
    }
  end

  @doc "The microphone, when the player of `info` (its `player_info` entry) is not to see it."
  @spec hidden(map(), map()) :: MapSet.t(non_neg_integer())
  def hidden(%{housing: %{residence: residence, microphone: guid}}, info) do
    if step(residence, info) == :open, do: MapSet.new(), else: MapSet.new([guid])
  end

  def hidden(_state, _info), do: MapSet.new()

  @doc "Is `unit_id` this residence's event microphone?"
  @spec unit?(map(), non_neg_integer()) :: boolean()
  def unit?(%{housing: %{microphone: guid}}, unit_id), do: guid == unit_id
  def unit?(_state, _unit_id), do: false

  @doc "A player came in: say it when this home's microphones do nothing for them, though they have not sung here."
  @spec entered(map(), non_neg_integer(), pid()) :: :ok
  def entered(%{housing: %{residence: residence, microphone: _}} = state, guid, connection) do
    if step(residence, state.player_info[guid] || %{}) == :same_mark do
      Logger.info(
        "[Housing] residence #{residence.id} shares its mark with a home #{guid} sang at"
      )

      packet = ServerChat.system(@same_mark)
      {:ok, writer} = ServerChat.write(packet, PacketWriter.new())
      Connection.send_packet(connection, ServerChat.opcode(), PacketWriter.to_binary(writer))
    end

    :ok
  end

  def entered(_state, _guid, _connection), do: :ok

  # What the step is to the player here: `:open` (they can sing), `:sung` (they have, in this home), `:same_mark`
  # (they have in another home with this one's bit), or nil: no such step, or their own home.
  defp step(%{owner_id: owner}, %{character: %{id: owner}}), do: nil

  defp step(residence, %{quests: %QuestLog{} = log}) do
    with id when id != nil <- Enum.find(@quests, &QuestLog.objective_active?(log, &1, @step)),
         {:ok, %{objectives: objectives}} <- Info.get(id) do
      quest = log.quests[id]
      objective = Enum.at(objectives, @step)

      cond do
        QuestLog.unit_used?(quest, objective.id, {:residence, residence.id, :visited}) ->
          :sung

        QuestLog.checklist_bit?(quest, objective, @step, ResidenceSteps.bit(residence.id)) ->
          :same_mark

        true ->
          :open
      end
    else
      _ -> nil
    end
  end

  defp step(_residence, _info), do: nil
end
