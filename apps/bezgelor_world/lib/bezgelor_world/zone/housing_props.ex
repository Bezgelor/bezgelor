defmodule BezgelorWorld.Zone.HousingProps do
  @moduledoc """
  Usable decor (active props) in a residence's zone instance.

  537 creatures are named by HousingDecorInfo.`creature2IdActiveProp` for 684
  decor (trainer dummies, critters, the mannequins' models). A placed decor
  with one has that creature standing at its position; crating, moving or
  destroying the decor removes or moves it. The client is told which unit
  belongs to which decor with ServerHousingAttachUnitToDecorItem (0x053A), to
  everyone in the residence when the prop appears and to a player entering.

  The prop is an ordinary creature (`Zone.Creatures`) of its Creature2's own
  faction, marked passive: it never aggroes. One whose faction the players may
  attack (the five Holo-Targets, `Props.training_dummy?/1`) is a training dummy
  instead (`Zone.CreatureCombat.training_dummy?/1`): it takes hits and never
  hits back, and a destroyed one stands again after 10 s. Decor positions are in the residence's own axes, or
  the house building's; the prop is spawned at the decor's place in the world (`Housing.Rules.decor_axes/2`,
  `world_place/3`). Display infos come from
  `apps/bezgelor_data/priv/data/housing_props.json` (`tools/housing/generate_props.py`).

  The client draws the decor and its unit, so one of the two is sent unseen (`Props.drawn_by/1`): the unit with an
  invisible model, or, for a Holo-Target, the decor at a hundredth of its size (`as_seen/2`, `as_stored/2`). In the
  edit mode a click on the unit selects the decor it is attached to, so it needs no exception. (The client does not
  tell when the player is done: closing the decorating window leaves its edit mode on.)

  A mannequin's unit wears its costume (`Housing.Mannequins`) and stands in StandState 13, in which the client gives
  it the pose of the decor it is attached to. A change of clothes is shown on the standing unit: the client's costume
  window is open on it.

  `reconcile/2` brings the props in line with the decor after any change; it
  walks the residence's decor once and only touches the creatures that differ
  (state: `state.housing.props`, decor id => `%{guid, creature_id, position, yaw, visuals}`).
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing.{Mannequins, Plugs, Props, Residence, Rules}
  alias BezgelorWorld.Quest.ResidenceSteps
  alias BezgelorWorld.Zone.Creatures

  require Logger

  # The scale of a decor that only its unit draws (designed): too small to see, and still a decor to the client.
  @hidden_scale 0.01

  # A destroyed training dummy is back after this long (designed).
  @dummy_respawn_ms 10_000

  # The turn (radians) from which a unit is placed anew: a decor that is sent back as it was comes with a rotation
  # that differs in its last bits.
  @turned 0.001

  @doc """
  Spawn, move and remove the props to match the residence's decor. `before` is the decor there was: the players are
  told again which unit belongs to a decor that changed and kept its unit, for they were sent that decor anew.
  """
  @spec reconcile(map(), map()) :: map()
  def reconcile(state, before \\ %{})

  def reconcile(%{housing: %{residence: r}} = state, before) do
    have = Map.get(state.housing, :props, %{})
    want = wanted(r)

    gone = Map.keys(have) -- Map.keys(want)
    state = Enum.reduce(gone, put_in(state.housing[:props], have), &remove(&2, &1))

    Enum.reduce(want, state, fn {decor_id, w}, st ->
      case Map.get(st.housing.props, decor_id) do
        nil -> spawn_prop(st, r, decor_id, w)
        %{creature_id: c, position: p, yaw: y} = prop when c == w.creature_id and p == w.position and abs(y - w.yaw) < @turned ->
          if sent_anew?(r, before[decor_id], r.decor[decor_id]), do: attach(st, r.id, decor_id, prop.guid)
          show_clothes(st, decor_id, prop, w)

        _ -> st |> remove(decor_id) |> spawn_prop(r, decor_id, w)
      end
    end)
  end

  def reconcile(state, _before), do: state

  defp sent_anew?(_r, nil, _now), do: false
  defp sent_anew?(r, was, now), do: Residence.packet_decor(r, was) != Residence.packet_decor(r, now)

  defp show_clothes(state, _decor_id, %{visuals: visuals}, %{visuals: visuals}), do: state

  defp show_clothes(state, decor_id, %{guid: guid} = prop, w) do
    creatures = Creatures.show_visuals(state.zone_creatures, guid, Mannequins.body(w.creature_id), w.visuals)
    props = Map.put(state.housing.props, decor_id, %{prop | visuals: w.visuals})
    %{state | zone_creatures: creatures, housing: %{state.housing | props: props}}
  end

  # decor id => %{creature_id, position, yaw, display_info, visuals} (in the world) for the placed decor with an
  # active prop.
  @doc false
  def wanted(r) do
    # Interior wallpaper (type 3) holds a HousingWallpaperInfo id, not a decor row.
    for {id, %{decor_type: type, decor_info_id: info_id} = d} <- r.decor,
        type not in [0, 3],
        %{creature2IdActiveProp: creature} = row when creature > 0 <- [Data.decor(info_id)],
        display = Props.unit_display(row),
        into: %{} do
      {position, yaw} = Rules.world_place(d.position, d.rotation, Rules.decor_axes(r, Map.get(d, :plot_index)))
      {id, %{creature_id: creature, position: position, yaw: yaw, display_info: display, visuals: Mannequins.visuals(d)}}
    end
  end

  defp spawn_prop(state, r, decor_id, %{creature_id: creature, position: {x, y, z}, yaw: yaw} = w) do
    dummy? = Props.training_dummy?(creature)

    spawn_def = %{
      entity_type: 0,
      creature_id: creature,
      position: [x, y, z],
      rotation: {yaw, 0.0, 0.0},
      # Where the decor is, on a floor, a table or another decor: not set down on the ground.
      keep_height: true,
      area_id: 0,
      # The house's plot: by it the client knows whose residence the unit stands on. A mannequin can be used only by the
      # residence's owner (its Creature2 row's prerequisiteIdAnimState 22570), and without it by nobody.
      socket_id: Plugs.plot_socket_id(r.property_info_id, 0),
      display_info: w.display_info,
      outfit_info: 0,
      faction1: Props.faction(creature),
      faction2: 0,
      respawn_time_ms: if(dummy?, do: @dummy_respawn_ms, else: 0),
      training_dummy: dummy?,
      designed: true,
      # The home's own bit in a housing quest step's mask (BezgelorWorld.Quest.ResidenceSteps): the
      # client reads it to tell the home the player has sung in from the ones still to visit.
      quest_checklist_idx: ResidenceSteps.bit(r.id),
      housing: %{residence_id: r.id, decor: decor_id, kind: :prop}
    }

    spawn_def = if Mannequins.body(creature), do: Map.merge(spawn_def, mannequin(w)), else: spawn_def

    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, cs} ->
        cs = if dummy?, do: cs, else: Creatures.update(cs, guid, &passive/1)
        props = Map.put(state.housing.props, decor_id, %{guid: guid, creature_id: creature, position: {x, y, z}, yaw: yaw, visuals: w.visuals})

        Logger.info("[Housing] decor #{decor_id} of residence #{r.id}: active prop #{creature} (unit #{guid})", residence_id: r.id)
        :telemetry.execute([:bezgelor, :housing, :active_prop], %{count: 1}, %{action: :spawn, creature_id: creature})
        Bezgelor.Events.emit(:housing_active_prop, %{residence_id: r.id, decor_info_id: creature, action: :spawn})

        attach(state, r.id, decor_id, guid)
        %{state | zone_creatures: cs, housing: %{state.housing | props: props}}

      {{:error, reason}, cs} ->
        Logger.warning("[Housing] active prop #{creature} for decor #{decor_id} not spawned: #{inspect(reason)}")
        %{state | zone_creatures: cs}
    end
  end

  # What a mannequin's unit is created with besides: its clothes and its StandState (stat 12).
  defp mannequin(w),
    do: %{visible_items: w.visuals, stat_overrides: [%{stat_id: 12, value: Mannequins.stand_state()}]}

  # Never aggro: a passive flag the combat code honours.
  defp passive(c), do: Map.update(c, :script_flags, %{passive: true}, &Map.put(&1, :passive, true))

  defp remove(state, decor_id) do
    case Map.pop(state.housing.props, decor_id) do
      {nil, _} ->
        state

      {%{guid: guid}, props} ->
        :telemetry.execute([:bezgelor, :housing, :active_prop], %{count: 1}, %{action: :remove})
        %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid), housing: %{state.housing | props: props}}
    end
  end

  @doc "Tell a player entering the residence which units belong to which decor."
  @spec introduce(map(), pid()) :: :ok
  def introduce(%{housing: %{residence: r} = h}, connection) do
    for {decor_id, %{guid: guid}} <- Map.get(h, :props, %{}), do: send_attach(connection, r.id, decor_id, guid)
    :ok
  end

  def introduce(_state, _connection), do: :ok

  @doc """
  Messages as the players get them: a decor that only its unit draws (`Props.drawn_by/1`) is `@hidden_scale` big. One
  that other decor is linked to keeps its size: the client places the linked ones by it.
  """
  @spec as_seen(map() | nil, [struct()]) :: [struct()]
  def as_seen(residence, packets) do
    Enum.map(packets, fn
      %P.ServerHousingResidenceDecor{decor: decor} = packet -> %{packet | decor: Enum.map(decor, &hide(residence, &1))}
      packet -> packet
    end)
  end

  defp hide(residence, entry) do
    if unit_alone?(entry) and not Enum.any?(residence.decor, fn {_id, d} -> d.parent_id == entry.id end),
      do: %{entry | scale: @hidden_scale},
      else: entry
  end

  @doc """
  A decor update as it is to be stored. The client sends a decor it moves back with the size it was given: for one
  that was sent `@hidden_scale` big, that is the size the residence has for it.
  """
  @spec as_stored(map(), map()) :: map()
  def as_stored(residence, %{scale: scale} = update) when is_number(scale) and scale <= 2 * @hidden_scale do
    case Map.get(residence.decor, update.id) do
      %{scale: own} = decor -> if unit_alone?(%{decor | decor_type: 4}), do: %{update | scale: own}, else: update
      nil -> update
    end
  end

  def as_stored(_residence, update), do: update

  # A crated decor (0) is not drawn, and interior wallpaper (3) holds a HousingWallpaperInfo id.
  defp unit_alone?(%{decor_type: type, decor_info_id: info_id}) when type not in [0, 3] do
    case Data.decor(info_id) do
      %{creature2IdActiveProp: creature} = row when creature > 0 -> Props.drawn_by(row) == :unit_alone
      _ -> false
    end
  end

  defp unit_alone?(_entry), do: false

  @doc "The unit a decor's prop is, or nil."
  @spec unit_of(map(), non_neg_integer()) :: non_neg_integer() | nil
  def unit_of(state, decor_id), do: get_in(state, [:housing, :props, decor_id, :guid])

  defp attach(state, residence_id, decor_id, guid) do
    for {_g, %{connection: pid}} <- state.player_info, do: send_attach(pid, residence_id, decor_id, guid)
    :ok
  end

  @doc false
  def send_attach(pid, residence_id, decor_id, guid) do
    packet = attach_message(residence_id, decor_id, guid)
    {:ok, writer} = P.ServerHousingAttachUnitToDecorItem.write(packet, BezgelorProtocol.PacketWriter.new())
    Connection.send_packet(pid, P.ServerHousingAttachUnitToDecorItem.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer))
  end

  defp attach_message(residence_id, decor_id, guid),
    do: %P.ServerHousingAttachUnitToDecorItem{residence_id: residence_id, decor_id: decor_id, unit_id: guid}
end
