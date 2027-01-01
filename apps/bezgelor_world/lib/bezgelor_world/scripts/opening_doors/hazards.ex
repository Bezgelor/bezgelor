defmodule BezgelorWorld.Scripts.OpeningDoors.Hazards do
  @moduledoc false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.OpeningDoorsRescue
  alias BezgelorWorld.Script.{Context, TimedHazard}

  # Hazard 168, Primal Pressure Levels. The transfer clock is per player,
  # but all players in the room see the same pressure and the same waves.
  @pressure 168
  @maximum 350
  def initial_pressure, do: 200
  def next_pressure(meter), do: rem(meter, @maximum) + 10
  def peak?(meter), do: meter == @maximum

  def pressure(guid, meter, action) do
    hazards =
      if action == :remove do
        []
      else
        [ServerHazardList.hazard(hazard_id: @pressure, type: 3, meter: meter, max: @maximum)]
      end

    code =
      case action do
        :enable -> ServerHazardAction.enable()
        :update -> ServerHazardAction.updated()
        :remove -> ServerHazardAction.remove()
      end

    # The client needs the list before it can resolve an enable or update.
    [
      {:packet, guid, %ServerHazardList{hazards: hazards}},
      {:packet, guid, %ServerHazardAction{hazard_id: @pressure, action: code}}
    ]
  end

  # The lab, the west passage, Core Control and both sides of the rescue.
  # Placement is estimated from WorldLocation2 (38976, 38965, 38936 and
  # 51206) and Exolab_010 props. Keep the ramp and pads clear. The first four
  # stand at the sides of the pad, measured on the two recordings' frames
  # with the Avatar's marker 39041: the floor ahead of the pad is clear.
  @fires [
    {-20.0, -147.69, -5.0},
    {23.0, -147.69, -14.0},
    {-28.0, -147.6, -36.0},
    {24.0, -147.6, -32.0},
    {-6.0, -147.65, -47.0},
    {-31.0, -147.69, -52.0},
    {31.0, -147.69, -52.0},
    {-15.0, -147.69, -70.0},
    {18.0, -147.69, -71.0},
    {-5.5, -147.69, -95.5},
    {2.5, -147.69, -95.5},
    {11.0, -147.37, -95.65},
    {-28.0, -147.65, -101.25},
    {31.0, -147.65, -101.25},
    {-39.0, -151.86, -153.0},
    {39.0, -151.86, -153.0},
    {-5.0, -151.60, -166.88},
    {4.5, -151.60, -166.88},
    {-24.0, -152.12, -181.0},
    {24.0, -152.12, -181.0},
    {-11.0, -152.08, -192.31},
    {12.0, -152.08, -192.73},
    {-18.0, -152.12, -213.0},
    {19.0, -152.12, -215.0},
    {-7.0, -152.12, -222.0},
    {7.0, -152.12, -222.0},
    {-5.0, -148.42, -244.0},
    {5.0, -148.42, -244.0},
    {-2.5, -148.21, -252.0},
    {2.5, -148.21, -252.0},
    {0.0, -148.59, -258.4},
    {-8.5, -149.57, -294.8},
    {8.5, -149.57, -294.8}
  ]
  @flags %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  # Straight floor splines across the lab, side passages and Core Control.
  # Their assignment to wind and ice and the speed are inferred from the escape.
  @lanes [
    {14_937, :wind},
    {14_976, :ice},
    {14_977, :ice},
    {14_983, :wind},
    {14_984, :wind},
    {14_986, :ice}
  ]
  @alert 72_924

  def start(:escape, guid) do
    # Display 23000 is the same fire and decal as spell 47111. The scenery
    # lasts through the rescue without casting that spell's area damage.
    fires =
      case Store.get_creature_full(48_922) do
        {:ok, _} -> place(guid, :lab_fires, 48_922, @fires, display_info: 23_000, faction: 233)
        :error -> []
      end

    # Effect 188654 lasts until removed. A visual-only cast finishes immediately
    # and drops the lab's alert sky (546) with it.
    [{:apply_aura, guid, @alert}] ++
      fires ++ [field_timer(guid, :start), timer(guid, 2_000, :rock)]
  end

  # The flames that stand between the low camera of the rescue and the recordings' picture.
  @before_camera [{-7.0, -222.0}, {7.0, -222.0}, {12.0, -192.73}]
  def before_camera?({x, _, z}), do: {x, z} in @before_camera

  def stop_attacks(guid) do
    [
      {:cancel_timer, {:lab_hazard, :escape, guid}},
      {:cancel_timer, {:lab_hazard, :field, guid}},
      {:remove_aura, guid, 47_118},
      {:despawn, caster(guid)}
    ] ++ for {lane, _} <- @lanes, do: {:despawn, {:spawned, {{:lab_lane, lane}, guid}}}
  end

  def stop(guid) do
    stop_attacks(guid) ++
      [{:despawn, {:spawned, {:lab_fires, guid}}}, {:remove_aura, guid, @alert}]
  end

  # Spell 47046's fireball hits before the camera takes over. Use a private
  # effect batch (no camera or UI change) and a real flight down the ramp.
  # The fallen pose expires even if the rescue is interrupted.
  def blast(guid) do
    source = Cinematic.next_id()
    missile = Cinematic.next_id()
    notify = %World.ServerCinematicNotify{delay: 3_000}

    frames = [
      notify,
      %World.ServerCinematicActorAdd{
        unit_id: source,
        creature2_id: 48_861,
        create_flags: 0x2,
        position: {0.0, -146.0, -258.4}
      },
      %World.ServerCinematicMissileActorAdd{
        missile_actor_unit_id: missile,
        from_unit_id: source,
        to_unit_id: guid,
        spell4_client_missile_id: 6671
      },
      %World.ServerCinematicMissileActorRemove{delay: 100, missile_actor_unit_id: missile},
      %World.ServerCinematicActorRemove{delay: 100, unit_id: source}
    ]

    effects =
      for {id, delay, stop} <- [{31_371, 100, 1000}, {7573, 100, 1000}, {32_109, 1000, 2950}],
          packet_id = Cinematic.next_id(),
          frame <- [
            %World.ServerCinematicVisualEffectAdd{
              delay: delay,
              unit_id: guid,
              visual_effect_unique_id: packet_id,
              visual_effect_id: id
            },
            %World.ServerCinematicVisualEffectEnd{delay: stop, visual_effect_unique_id: packet_id}
          ],
          do: frame

    packets = frames ++ effects ++ [notify, %World.ServerCinematicComplete{}]

    Enum.map(packets, &{:packet, guid, &1}) ++
      [
        {:push, guid, OpeningDoorsRescue.landing(), flight: %{ms: 1000, height: 2.5}},
        {:timer, {:rescue_scene, guid}, 3_000}
      ]
  end

  def tick(:field, guid, state, ctx) do
    case Context.player(ctx, guid) do
      %{alive?: true, position: at} -> field(ctx, guid, at, state)
      _ -> stop(guid)
    end
  end

  def tick(:escape, guid, kind, ctx) do
    case Context.player(ctx, guid) do
      %{alive?: true, position: {x, y, z} = at}
      when abs(x) <= 52 and y > -165 and y < -130 and z > -270 and z < -18 ->
        wave(guid, kind, at, ctx)

      %{alive?: true} ->
        [{:despawn, caster(guid)}, timer(guid, 1_000, :rock)]

      _ ->
        stop(guid)
    end
  end

  defp field_timer(guid, state), do: {:timer, {:lab_hazard, :field, guid}, 250, state}

  defp field(ctx, guid, _at, :start) do
    spared = Enum.map(Context.players(ctx), & &1.guid)

    # Ignore the tangent control points outside each lane's actual path.
    movers =
      for {lane, kind} <- @lanes,
          [_, from, to, _] <- [TimedHazard.lane(lane)],
          action <- patrol(guid, lane, kind, from, to, spared),
          do: action

    movers ++ [field_timer(guid, {nil, nil})]
  end

  # Resolve contact against the live, interpolated positions. A single burn
  # per two seconds even where decals overlap. 47118 ticks on the primary
  # target only, unlike 47111's indefinite area damage.
  defp field(ctx, guid, at, {burn, gust}) do
    now = Context.now(ctx)
    fire = if is_nil(burn) or now >= burn, do: contact(ctx, {:lab_fires, guid}, at)

    mover =
      if is_nil(gust) or now >= gust do
        Enum.find_value(@lanes, fn {lane, kind} ->
          if unit = contact(ctx, {{:lab_lane, lane}, guid}, at), do: {kind, unit}
        end)
      end

    burns = if fire, do: [{:apply_aura, guid, 47_118, fire, parent: 47_111}], else: []

    hits =
      case mover do
        {:wind, unit} -> [{:apply_aura, guid, 46_982, unit, parent: 46_973}]
        {:ice, unit} -> [{:apply_aura, guid, 47_051, unit, parent: 47_052}]
        nil -> []
      end

    next = {if(fire, do: now + 2_000, else: burn), if(mover, do: now + 4_000, else: gust)}
    burns ++ hits ++ [field_timer(guid, next)]
  end

  defp patrol(guid, lane, kind, from, to, spared) do
    {unit, spell} = if kind == :wind, do: {48_677, 46_973}, else: {48_869, 47_052}
    tag = {:lab_lane, lane}
    source = {:spawned, {tag, guid}}

    place(guid, tag, unit, from, faction: 233) ++
      [
        {:cast, source, spell, source, spared: spared},
        {:patrol, source, [from, to], speed: 4.0, mode: :back_and_forth}
      ]
  end

  defp contact(ctx, tag, at) do
    Enum.find(Context.spawned(ctx, tag), fn unit ->
      case Context.creature(ctx, unit) do
        %{position: pos, alive?: true} -> Context.distance(pos, at) <= 5.0
        _ -> false
      end
    end)
  end

  # Sweep the open rooms, leaving the narrow passages to rockfalls.
  # Focus of Air attaches the 5 m circle (14245) to the moving caster.
  # Spare everyone on the warning. Only the marked impact can deal damage.
  defp wave(guid, :wind, {x, y, z} = at, ctx)
       when z > -110 or (z < -170 and z > -225) do
    from = {if(x > 0, do: x - 10.0, else: x + 10.0), y, z}

    with {:ok, _} <- Store.get_creature_full(48_677),
         {:ok, _} <- Store.get(:spells, 46_973) do
      spared = Enum.map(Context.players(ctx), & &1.guid)
      source = caster(guid)

      place(guid, :lab_hazard, 48_677, from, faction: 233) ++
        [
          {:cast, source, 46_973, source, spared: spared},
          {:move_to, source, at, 4.0},
          timer(guid, 2_500, {:impact, at})
        ]
    else
      _ -> [{:despawn, caster(guid)}, timer(guid, 5_500, :rock)]
    end
  end

  # The spike strikes where the wind was heading. Its proxy names 47051
  # in dataBits01 without a tick interval. Resolve it once inside the 5 m
  # circle. Play the wind column without displacing the player through walls.
  defp wave(guid, {:impact, marked}, at, ctx) do
    hit =
      if Context.distance(at, marked) <= 5.0 do
        [
          {:visual, guid, 46_982},
          {:apply_aura, guid, 47_051, caster(guid), parent: 47_052}
        ]
      else
        []
      end

    cast_at(ctx, guid, marked, 48_852, 47_052, hit) ++ [timer(guid, 3_000, :rock)]
  end

  defp wave(guid, kind, at, ctx) when kind in [:rock, :wind] do
    cast_at(ctx, guid, at, 48_756, 47_003, []) ++ [timer(guid, 5_500, :wind)]
  end

  defp cast_at(ctx, guid, at, unit, spell, hit) do
    with {:ok, _} <- Store.get_creature_full(unit),
         {:ok, _} <- Store.get(:spells, spell) do
      # The Ice Field caster defaults to a Lopp. Use the lab's InvisibleMan.
      opts = if unit == 48_852, do: [display_info: 25_535], else: []
      others = for p <- Context.players(ctx), p.guid != guid, do: p.guid
      source = caster(guid)

      place(guid, :lab_hazard, unit, at, [faction: 233] ++ opts) ++
        [{:cast, source, spell, source, spared: others} | hit]
    else
      _ -> [{:despawn, caster(guid)}]
    end
  end

  defp place(guid, kind, unit, at, opts) do
    tag = {kind, guid}
    source = {:spawned, tag}

    [
      {:despawn, source},
      {:spawn, unit, at, [tag: tag, only_for: guid] ++ opts},
      {:set_flags, source, @flags},
      {:auto_attack, source, false}
    ]
  end

  defp caster(guid), do: {:spawned, {:lab_hazard, guid}}
  defp timer(guid, ms, kind), do: {:timer, {:lab_hazard, :escape, guid}, ms, kind}
end
