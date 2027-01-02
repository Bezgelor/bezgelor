defmodule BezgelorWorld.Spell.ChainBounceTest do
  @moduledoc """
  Chain Lightning, the Engineer's Tier 8 Electrocute (GitHub #2911): "bounces up to $(spell=80425.sc) times between
  foes within $(spell=70410.aoeMax)m of each other" (text 489811; stack group 1504, cap 5; constraints 420, 5 m, one
  unit).

  The client's rows: 70410 and 80424 each hurt their primary target, cast each other at a telegraph target 1 ms later
  while the caster has fewer than 5 stacks of 80425 (Prerequisite 37947, type 60), and put a stack of 80425 on their
  caster. The stacks are the caster's own, and the next foe is another one than the foe just hit. The weapon rune's
  Chain Lightning (81816 / 81818, stacks 81817) has the same rows.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [creature: 2]

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Spell.{AoeTargets, Auras, Caster, PlayerProperties, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log

  @electrocute_t4 55_649
  @electrocute_t8 55_653
  @chain 70_410
  @chain_back 80_424
  @stacks 80_425
  @volatility 6
  @steadfast 48_117
  @evasion 87_860
  @furor 82_535

  @pos {1000.0, 10.0, 1000.0}
  @caster 0x2000_0001
  @other_caster 0x2000_0002
  @first 0x4000_0001
  @second 0x4000_0002

  test "Explosive Ammo hits the primary once and the four closest other foes within six metres" do
    foes = for i <- 0..5, do: creature(@first + i, 12.0 + i)
    outside = creature(@first + 6, 21.0)

    for {units, count} <- [{foes, 5}, {Enum.take(foes, 3), 3}] do
      actions = run(70_812, @first, player(), [outside | Enum.reverse(units)])
      hits = for {:damage, guid, _, _} <- actions, do: guid
      assert Enum.sort(hits) == Enum.map(Enum.take(units, count), & &1.guid)
    end
  end

  describe "one hit of the chain" do
    for {name, chain, back, stacks} <- [
          {"Electrocute's Chain Lightning", @chain, @chain_back, @stacks},
          {"Electrocute's Chain Lightning, on its way back", @chain_back, @chain, @stacks},
          {"the weapon rune's Chain Lightning", 81_816, 81_818, 81_817}
        ] do
      test "#{name} goes on to the other foe while its caster has fewer than 5 stacks of its own" do
        foes = [creature(@first, 4.0), creature(@second, 7.0)]
        next = fn stacks -> bounces(unquote(chain), unquote(back), stacks, foes) end

        assert next.(%{}) == [@second]
        assert next.(%{{unquote(stacks), @caster} => 4}) == [@second]
        assert next.(%{{unquote(stacks), @caster} => 5}) == []
      end

      test "#{name} does not count the stacks another caster put on the unit" do
        foes = [creature(@first, 4.0), creature(@second, 7.0)]
        next = fn stacks -> bounces(unquote(chain), unquote(back), stacks, foes) end

        assert next.(%{{unquote(stacks), @other_caster} => 5}) == [@second]

        assert next.(%{{unquote(stacks), @other_caster} => 1, {unquote(stacks), @caster} => 5}) ==
                 []
      end
    end

    test "never goes back to the foe it just hit, nor to one out of its 5 m" do
      assert bounces(@chain, @chain_back, %{}, [creature(@first, 4.0)]) == []
      # 5 m and the foe's hit radius (1 m).
      assert bounces(@chain, @chain_back, %{}, [creature(@first, 4.0), creature(@second, 10.1)]) ==
               []

      assert bounces(@chain, @chain_back, %{}, [creature(@first, 4.0), creature(@second, 9.9)]) ==
               [@second]
    end

    test "takes one of several foes beside it" do
      foes = [
        creature(@first, 4.0),
        creature(@second, 6.0),
        creature(0x4000_0003, 7.0),
        creature(0x4000_0004, 8.0)
      ]

      # The choice is random (targetSelection 3).
      for _ <- 1..20 do
        assert [next] = bounces(@chain, @chain_back, %{}, foes)
        assert next in [@second, 0x4000_0003, 0x4000_0004]
      end
    end
  end

  test "a chain is two spells that cast each other at a telegraph target; other areas round a target are not" do
    chain? = fn id -> AoeTargets.chain?(%{id: id}) end

    # Electrocute's (and its copy), the weapon runes' Chain Lightning and Rejuvenating Bonds.
    for id <- [@chain, @chain_back, 86_883, 86_884, 81_816, 81_818, 81_906, 81_909],
        do: assert(chain?.(id), "#{id}")

    # The chain's first cast 80426 and its stacks, Esper Crush's hit, Unstable Anomaly, Urgency's damage.
    for id <- [80_426, @stacks, 42_297, 34_669, 41_704], do: refute(chain?.(id), "#{id}")
  end

  # The other kind of row the same reading reaches: Steadfast (48117) always casts "Deflect Addition" (87860) once
  # (row 229951), and once more (row 229998) while a spell of group 761, the Furor rune set (82535), is on the
  # Stalker and cast by the other unit (Prerequisite 44160, type 130).
  test "Steadfast casts Deflect Addition once more under the Stalker's own Furor rune set alone" do
    assert steadfast_casts([{82_535, @caster}]) == [87_860, 87_860]
    assert steadfast_casts([{82_535, @other_caster}]) == [87_860]
    assert steadfast_casts([]) == [87_860]
  end

  describe "in a zone" do
    setup do
      packet_log(false)
      {zone, world} = start_zone()
      {:ok, zone: zone, world: world}
    end

    test "a chain hits its first foe and bounces 5 times between the two", ctx do
      engineer = engineer(ctx, 1)
      [first, second, far] = foes(ctx, 1, [4.0, 7.0, 20.0])

      chain(ctx, engineer, first)

      assert hit_order(collect(700, 1), engineer) == [first, second, first, second, first, second]
      assert hurt?(ctx, first) and hurt?(ctx, second)
      refute hurt?(ctx, far)
    end

    test "a chain at a lone foe hits it once", ctx do
      engineer = engineer(ctx, 1)
      [first, _far] = foes(ctx, 1, [4.0, 20.0])

      chain(ctx, engineer, first)

      assert hit_order(collect(700, 1), engineer) == [first]
    end

    test "two Engineers' chains on the same foes each bounce 5 times", ctx do
      [one, two] = for id <- 1..2, do: engineer(ctx, id)
      [first, second] = foes(ctx, 1, [4.0, 7.0])

      chain(ctx, one, first)
      chain(ctx, two, second)
      packets = collect(700, 1)

      assert hit_order(packets, one) == [first, second, first, second, first, second]
      assert hit_order(packets, two) == [second, first, second, first, second, first]
    end

    # The Furor rune set's text 708866: Steadfast "builds an additional $(spell=82535.lasdata09) stack of" Evasion.
    test "Steadfast builds one more stack of Evasion under the Stalker's own Furor rune set",
         ctx do
      [plain, runed] = for id <- 1..2, do: stalker(ctx, id)
      send(zone_pid(ctx.zone), {:spec_auras, runed, [], [@furor]})
      eventually(fn -> stacks(ctx, runed, @furor) == 1 end, 3_000, "the rune set never went on")

      for guid <- [plain, runed], do: cast(ctx.zone, guid, {:spell4, @steadfast}, guid)
      eventually(fn -> stacks(ctx, plain, @evasion) > 0 end, 3_000, "Steadfast gave no Evasion")
      eventually(fn -> stacks(ctx, runed, @evasion) > 0 end, 3_000, "Steadfast gave no Evasion")

      assert stacks(ctx, runed, @evasion) == stacks(ctx, plain, @evasion) + 1
    end

    test "each chain of Tier 8 Electrocute's channel bounces 5 times, Tier 4's casts no chain",
         ctx do
      engineer = engineer(ctx, 1)
      [first, second] = foes(ctx, 1, [4.0, 7.0])

      press(ctx, engineer, @electrocute_t4, first)
      assert hit_order(collect(3_800, 1), engineer) == []

      press(ctx, engineer, @electrocute_t8, first)
      hits = hit_order(collect(3_800, 1), engineer)

      # A chain starts every 751 ms (80426), after the stacks of the one before ran out (80425, 501 ms).
      chains = Enum.chunk_every(hits, 6)
      for chain <- chains, do: assert(chain == [first, second, first, second, first, second])
      assert length(chains) >= 2, "the channel started #{length(chains)} chain(s)"
    end
  end

  # -- a real zone ------------------------------------------------------------------------------

  defp engineer(ctx, id),
    do: enter_player(ctx.zone, id, position: @pos, health: 1_000_000, class: 2, level: 50)

  defp stalker(ctx, id),
    do: enter_player(ctx.zone, id, position: @pos, health: 1_000_000, class: 5, level: 50)

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  # The stacks of `spell4_id` on player `guid`.
  defp stacks(ctx, guid, spell4_id) do
    auras = Map.get(zone_state(ctx.zone).player_info[guid], :auras) || %{}
    auras |> Auras.stack_counts() |> Map.get(spell4_id, 0)
  end

  # Still foes `distances` m ahead of the players, seen by player `id`.
  defp foes(ctx, id, distances) do
    viewer = ctx.zone |> zone_state() |> Map.fetch!(:player_info) |> Enum.find(&viewer?(&1, id))
    {_guid, %{connection: conn}} = viewer

    for distance <- distances do
      guid = spawn_creature(ctx.world, ahead(@pos, 0.0, distance), health: 50_000_000, level: 50)
      :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
      view(guid, conn)
      guid
    end
  end

  defp viewer?({guid, _info}, id), do: guid == BezgelorCore.EntityId.player(id)

  defp chain(ctx, engineer, foe) do
    Instance.cast_spell(ctx.zone, engineer, %{
      spell4_id: @chain,
      target_id: foe,
      user_initiated: false
    })
  end

  defp press(ctx, engineer, spell4_id, foe) do
    Instance.change_vital(ctx.zone, engineer, @volatility, 100)
    flush_sent()
    cast(ctx.zone, engineer, {:spell4, spell4_id}, foe, System.unique_integer([:positive]))
  end

  # The foes `engineer`'s Chain Lightning was cast at, in order.
  defp hit_order(packets, engineer) do
    for {:server_spell_start, bin} <- packets,
        start = SpellPacketDecode.start(bin),
        start.caster_id == engineer and start.spell4_id in [@chain, @chain_back],
        do: start.primary_target_id
  end

  defp hurt?(ctx, guid), do: Instance.get_creature(ctx.zone, guid).entity.health < 50_000_000

  # -- one cast ---------------------------------------------------------------------------------

  # The units one server-made cast of `chain` at the first foe casts `back` at, from a caster with `stacks`.
  defp bounces(chain, back, stacks, foes) do
    caster = Map.put(player(), :aura_caster_stacks, stacks)
    done = run(chain, @first, caster, foes)

    # The hit itself is on the first foe alone, once.
    assert [@first] = for({:damage, guid, _, _} <- done, do: guid)
    for {:delayed_cast, _, %{spell4_id: ^back, target_id: guid}} <- done, do: guid
  end

  # The spells Steadfast casts, with the auras `{spell4_id, caster}` on the Stalker.
  defp steadfast_casts(aura_casters) do
    stalker = Map.merge(player(), %{class: 5, aura_casters: aura_casters})

    for {_to, :server_spell_start, bin} <- run(48_117, @caster, stalker, []),
        do: SpellPacketDecode.start(bin).spell4_id
  end

  # The actions of one server-made cast of `spell4_id` by `caster` at `target`.
  defp run(spell4_id, target, caster, others) do
    units = [caster | others]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    request = %{spell4_id: spell4_id, target_id: target, user_initiated: false}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    [{:schedule, ms, id} | _] = for {:schedule, _, _} = s <- actions, do: s
    {_state, done} = Caster.execute(state, id, caster, 1_000 + ms, world)
    done
  end

  defp player do
    %{
      guid: @caster,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 100_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(2, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: 2,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp creature(guid, distance) when is_float(distance) do
    position = ahead(@pos, 0.0, distance)

    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 70_967,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 50,
        health: 100_000,
        max_health: 100_000
      },
      spawn_def: %{faction1: 166, faction2: 166, entity_type: 0},
      ai: AI.new(position)
    })
    |> Map.put(:hit_radius, 1.0)
  end
end
