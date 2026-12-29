defmodule BezgelorWorld.Zone.Breath do
  @moduledoc """
  Breath under water in a zone instance (`BezgelorCore.Breath` has the rule and what the client
  fixes).

  The zone knows a player is in the water from the client's own movement mode: the client sends
  SetMode (ModeType 1, Swim) when it swims and SetModeDefault (Walk) when it comes out
  (`Zone.Instance.player_mode/3`). A swimmer is submerged while their feet are more than
  `head_depth/0` under the water's surface (`BezgelorData.Water`, from the client's map files): one
  who floats at the surface breathes. Where the files know no water (none generated, or water that is
  not the map's), a swimmer counts as submerged for as long as the client is in Swim mode
  (docs/design/designed-values.md, "Breath under water").

  Cheap by construction: a player who is not swimming and has a full meter has no `:swim` or
  `:breath` in their info, and `tick/3` only looks at those that have one. It runs on the
  zone's once-a-second tick and works out the time since the player's last step itself, so a late
  tick costs the right amount.

  A swimmer's meter is sent to them alone (`ServerEntityStatUpdateFloat`, stat 19), whenever it
  changes; once it is back to 100 it is sent one last time and forgotten. An empty meter hurts them
  through the zone's damage pipeline (`hit`, the health update's Suffocate flag 0x200).

  No drain and no damage for: a dead player or a ghost; a rider of a mount; a pilot or
  passenger of a vehicle; a taxi passenger; a player with a BreathDecay modifier of 0 or less
  (water breathing, and the air of `Zone.AirCircles`). The meter of such a player fills a step at a time, as at the
  surface.
  """

  alias BezgelorCore.Breath
  alias BezgelorData.Water
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateFloat
  alias BezgelorWorld.Spell.PropertyModifiers

  # Stat Unknown19 in NexusForever's Stat enum: the client's Breath (float).
  @stat_breath 19
  # UnitProperty2 BreathDecay.
  @breath_decay 125
  # UpdateHealthMask SuffocateDamage.
  @mask 0x200
  # ModeType Swim.
  @mode_swim 1
  # The longest time a tick is charged for (a zone that stalled does not drown its swimmers).
  @max_step_ms 5_000
  # A swimmer whose feet are no deeper than this is at the surface (designed: over the height of the tallest
  # races, so that nobody loses breath with the head out of the water).
  @head_depth 2.5

  @doc "The UpdateHealthMask of the damage of an empty meter."
  @spec health_mask() :: non_neg_integer()
  def health_mask, do: @mask

  @doc "Metres a swimmer's feet may be under the surface with the head out of the water."
  @spec head_depth() :: float()
  def head_depth, do: @head_depth

  @doc "The client's stat for the breath meter."
  @spec stat() :: non_neg_integer()
  def stat, do: @stat_breath

  @doc """
  The client says player `guid` is in movement mode `mode` (0 Walk, 1 Swim, 2 Slide, 3 Free).
  Swim starts the meter's clock; any other mode ends the swim (the meter then refills).
  """
  @spec mode(map(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def mode(state, guid, mode, now \\ System.monotonic_time(:millisecond)) do
    case state.player_info do
      %{^guid => info} ->
        swimming? = mode == @mode_swim

        cond do
          swimming? and Map.get(info, :swim) == nil ->
            put_in(state.player_info[guid], info |> Map.put(:swim, now) |> start_clock(now))

          not swimming? and Map.has_key?(info, :swim) ->
            put_in(state.player_info[guid], info |> Map.delete(:swim) |> start_clock(now))

          true ->
            state
        end

      _ ->
        state
    end
  end

  # A meter is stepped from the time of its last step: set when a player's state changes.
  defp start_clock(info, now), do: Map.put(info, :breath_at, now)

  @doc """
  Step the meter of every player who is swimming or has a meter that is not full, to `now`. `hit`
  is `fun.(state, guid, amount, mask)`, the zone's damage to a player. `depth` is `fun.(world_id,
  position)`, how far a point is under water (`BezgelorData.Water.depth/2`; asked for swimmers only).
  """
  @spec tick(
          map(),
          (map(), non_neg_integer(), pos_integer(), non_neg_integer() -> map()),
          integer(),
          (non_neg_integer() | nil, tuple() | nil -> {:ok, float()} | :unknown)
        ) ::
          map()
  def tick(state, hit, now \\ System.monotonic_time(:millisecond), depth \\ &Water.depth/2) do
    Enum.reduce(state.player_info, state, fn
      {guid, %{swim: _} = info}, state -> step_player(state, guid, info, hit, now, depth)
      {guid, %{breath: _} = info}, state -> step_player(state, guid, info, hit, now, depth)
      _, state -> state
    end)
  end

  defp step_player(state, guid, _info, hit, now, depth) do
    # The state may have changed under this reduction (a hit that killed another player, who
    # left the zone with it): the player's info is read again, and a player gone is not put back.
    case Map.fetch(state.player_info, guid) do
      {:ok, info} -> step_player(state, guid, info, state.entities[guid], hit, now, depth)
      :error -> state
    end
  end

  defp step_player(state, guid, info, entity, hit, now, depth) do
    breath = Map.get(info, :breath, Breath.max())
    seconds = min(now - Map.get(info, :breath_at, now), @max_step_ms) / 1000

    {submerged?, decay} = submerged(info, entity, &depth.(Map.get(state, :zone_id), &1))

    {breath, damage, info} =
      if Breath.drains?(submerged?, decay) do
        {breath, damage} = Breath.step(breath, submerged?, decay, seconds)
        {breath, damage, info}
      else
        {breath, info} = refill(breath, info, now)
        {breath, 0.0, info}
      end

    info = Map.put(info, :breath_at, now)

    info =
      if breath >= Breath.max() and not Map.has_key?(info, :swim),
        do: Map.drop(info, [:breath, :refill_at]),
        else: Map.put(info, :breath, breath)

    changed? = breath != Map.get(state.player_info[guid], :breath, Breath.max())
    state = put_in(state.player_info[guid], info)
    if changed?, do: send_meter(state, guid, breath)

    amount = damage_amount(entity, damage)
    if amount > 0, do: hit.(state, guid, amount, @mask), else: state
  end

  # The meter fills by a step at a time, the first at the next look, and never two within the interval, also when the player
  # was under water in between: coming up often gives no more air than staying up. The zone's tick is not exact: one a little
  # early counts.
  @tick_slack_ms 100
  defp refill(breath, info, now) do
    last = Map.get(info, :refill_at)

    cond do
      breath >= Breath.max() ->
        {breath, info}

      last == nil or now - last >= Breath.refill_every_ms() - @tick_slack_ms ->
        {Breath.refill(breath), Map.put(info, :refill_at, now)}

      true ->
        {breath, info}
    end
  end

  # Whether the player counts as under the water now, and their decay a second.
  defp submerged(info, entity, depth) do
    cond do
      not Map.has_key?(info, :swim) -> {false, Breath.default_decay()}
      exempt?(info, entity) -> {false, Breath.default_decay()}
      at_surface?(entity, depth) -> {false, Breath.default_decay()}
      true -> {true, decay(info, entity)}
    end
  end

  defp at_surface?(%{position: position}, depth) do
    case depth.(position) do
      {:ok, metres} -> metres <= @head_depth
      :unknown -> false
    end
  end

  defp exempt?(info, entity) do
    alive? = match?(%{health: health} when is_integer(health) and health > 0, entity)

    not alive? or Enum.any?([:mount, :vehicle, :taxi, :ghost], &(Map.get(info, &1) != nil))
  end

  # BreathDecay with the player's modifiers (UnitPropertyModifier auras on property 125).
  defp decay(info, entity) do
    modifiers =
      for {_key, %{modifier: %{property: @breath_decay}} = aura} <- Map.get(info, :auras, %{}),
          do: aura

    case modifiers do
      [] ->
        Breath.default_decay()

      _ ->
        %{@breath_decay => value} =
          PropertyModifiers.apply(
            %{@breath_decay => Breath.default_decay()},
            modifiers,
            entity.level || 1
          )

        value
    end
  end

  defp damage_amount(%{max_health: max}, fraction) when is_integer(max) and fraction > 0,
    do: Kernel.max(round(max * fraction), 1)

  defp damage_amount(_entity, _fraction), do: 0

  defp send_meter(state, guid, breath) do
    with %{connection: connection} when is_pid(connection) <- state.player_info[guid] do
      packet = %ServerEntityStatUpdateFloat{unit_id: guid, stat: @stat_breath, value: breath}

      {:ok, writer} =
        ServerEntityStatUpdateFloat.write(packet, BezgelorProtocol.PacketWriter.new())

      BezgelorProtocol.Connection.send_packet(
        connection,
        ServerEntityStatUpdateFloat.opcode(),
        writer
        |> BezgelorProtocol.PacketWriter.flush_bits()
        |> BezgelorProtocol.PacketWriter.to_binary()
      )
    end
  end
end
