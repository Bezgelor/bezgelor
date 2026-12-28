defmodule BezgelorWorld.Spell.ShockPulseT4Test do
  @moduledoc """
  GitHub #2911: Shock Pulse's fourth tier should have its cooldown shortened by Particle Ejector and
  Thresher, and it was not.

  Client data: from that tier (Spell4 55770) Shock Pulse puts "Shock Pulse - CDR Proc" (69487) on the
  Engineer for 10 s. Its two Proc rows cast a ModifySpellCooldown on Shock Pulse (Spell4Base 26775):

    * 174297, trigger 230, group 492 (the nine ranks of Particle Ejector, whose damage row is
      technology), at most once every 450 ms: 70465, -500 ms;
    * 228626, trigger 229, group 491 (the nine ranks of Thresher's damage spell, whose damage row is
      physical), at most once every 500 ms: 70466, -2500 ms.

  The zone fires both triggers (`Combat.AmpDamageTypeProcsTest`), but 69487 was not among their listeners.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Procs}
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @volatility 6

  @shock_pulse_t3 55_769
  @shock_pulse_t4 55_770
  @cdr_proc 69_487
  @ejector 34_658
  @thresher 52_133
  @thresher_damage 52_230
  @pulse_blast 26_468
  @ejector_cdr 70_465
  @thresher_cdr 70_466

  @me 0x2000_0001
  @foe 0x4000_0001

  describe "in a zone" do
    setup do
      {zone, world_id} = start_zone()

      player =
        enter_player(zone, 2_911, position: @pos, health: 1_000_000, class: 2, level: 50)

      {:ok, zone: zone, player: player, mob: still_target(zone, world_id)}
    end

    test "each Particle Ejector tick takes 0.5 s off, then Thresher 2.5 s", ctx do
      start = shock_pulse(ctx, @shock_pulse_t4)

      hit_with(ctx, {:spell4, @ejector})
      after_ejector = deadline(ctx, @shock_pulse_t4)
      assert start - after_ejector == 6 * 500

      hit_with(ctx, {:spell4, @thresher})
      assert after_ejector - deadline(ctx, @shock_pulse_t4) == 2_500
    end

    test "a rank below the tier keeps its whole cooldown", ctx do
      start = shock_pulse(ctx, @shock_pulse_t3)
      refute @cdr_proc in aura_spells(ctx)

      hit_with(ctx, {:spell4, @ejector})
      hit_with(ctx, {:spell4, @thresher})
      assert deadline(ctx, @shock_pulse_t3) == start
    end

    test "a hit from the player's own proc takes nothing off", ctx do
      start = shock_pulse(ctx, @shock_pulse_t4)
      casts_by_proc(ctx, @ejector)
      hit_with(ctx, {:spell4, @ejector})
      assert @cdr_proc in aura_spells(ctx)
      assert deadline(ctx, @shock_pulse_t4) == start
    end

    test "an ability neither row names takes nothing off", ctx do
      start = shock_pulse(ctx, @shock_pulse_t4)
      hit_with(ctx, @pulse_blast)
      assert @cdr_proc in aura_spells(ctx)
      assert deadline(ctx, @shock_pulse_t4) == start
    end
  end

  describe "the proc rows" do
    test "their groups name exactly the nine ranks of Thresher's damage and of Particle Ejector" do
      spells = Store.list(:spells)

      for {group, spell4, damage_type} <- [{491, @thresher_damage, 1}, {492, @ejector, 2}] do
        {:ok, %{base_spell_id: base}} = Store.get(:spells, spell4)
        ranks = for %{base_spell_id: ^base, id: id} <- spells, do: id
        members = for %{id: id} <- spells, group in Store.get_spell4_groups(id), do: id

        assert length(ranks) == 9
        assert Enum.sort(members) == Enum.sort(ranks)

        # Effect type 8 is Damage, 5 Transference (Thresher's ninth rank).
        for rank <- ranks do
          types =
            for %{effectType: effect, damageType: type} <- Store.get_spell4_effects(rank),
                effect in [5, 8],
                do: type

          assert Enum.uniq(types) == [damage_type], "rank #{rank}"
        end
      end
    end

    test "alternating types each answer from their own ability, once per window; magic never does" do
      auras = cdr_auras()

      assert {auras, [@thresher_cdr]} = fire(auras, :dealt_physical, @thresher_damage, 0)
      # The other type has its own window.
      assert {auras, [@ejector_cdr]} = fire(auras, :dealt_tech, @ejector, 0)
      assert {_, []} = fire(auras, :dealt_magic, @thresher_damage, 1_000)
      assert {_, []} = fire(auras, :dealt_magic, @ejector, 1_000)

      assert {_, []} = fire(auras, :dealt_tech, @ejector, 449)
      assert {_, []} = fire(auras, :dealt_physical, @thresher_damage, 499)
      assert {_, [@ejector_cdr]} = fire(auras, :dealt_tech, @ejector, 450)
      assert {_, [@thresher_cdr]} = fire(auras, :dealt_physical, @thresher_damage, 500)
    end

    test "neither answers the other type or the other ability" do
      auras = cdr_auras()
      assert {_, []} = fire(auras, :dealt_physical, @ejector, 0)
      assert {_, []} = fire(auras, :dealt_tech, @thresher_damage, 0)
      assert {_, []} = fire(auras, :dealt_damage, @ejector, 0)
      assert {_, []} = fire(auras, :dealt_damage, @thresher_damage, 0)
    end

    test "the same rows on a spell that is no listener stay unread" do
      other = Map.new(cdr_auras(), fn {id, aura} -> {id, %{aura | spell4_id: 1}} end)
      assert {_, []} = fire(other, :dealt_tech, @ejector, 0)
      assert {_, []} = fire(other, :dealt_physical, @thresher_damage, 0)
    end
  end

  # A target 4 m ahead that neither moves nor fights back. A creature spawns free to wander and
  # `spawn_creature/3` stops that a call later, without taking it back: when a zone tick came in
  # between (the first spawn of a run is slow) it stood beside the beam and Shock Pulse hit nothing.
  defp still_target(zone, world_id) do
    spot = ahead(@pos, 0.0, 4.0)
    mob = spawn_creature(world_id, spot, health: 50_000_000, level: 50)

    :ok =
      Instance.update_creature(zone, mob, fn creature ->
        creature
        |> put_in([:entity, Access.key!(:position)], spot)
        |> Map.merge(%{move: nil, auto_attack: false})
      end)

    mob
  end

  # Cast Shock Pulse and wait out its beams; when its cooldown ends (monotonic ms).
  defp shock_pulse(ctx, rank) do
    hit_with(ctx, {:spell4, rank})
    if rank == @shock_pulse_t4, do: assert(@cdr_proc in aura_spells(ctx))
    deadline(ctx, rank)
  end

  # Cast with a full resource, wait for the first hit and then until no hit has landed for 800 ms
  # (Particle Ejector ticks every half second).
  defp hit_with(ctx, spell) do
    :sys.replace_state(Instance.via_tuple(elem(ctx.zone, 0), elem(ctx.zone, 1)), fn state ->
      update_in(state.player_info[ctx.player][:vitals], &Map.put(&1 || %{}, @volatility, 100.0))
    end)

    before = health(ctx)
    cast(ctx.zone, ctx.player, spell, ctx.mob, System.unique_integer([:positive]))
    eventually(fn -> health(ctx) < before end, 5_000, "#{inspect(spell)} hit nothing")
    settle(ctx, health(ctx))
  end

  # Put a proc that casts `spell4` on the player, so its hits count as that proc's.
  defp casts_by_proc(ctx, spell4) do
    aura = %{
      effect_unique_id: 1,
      effect_id: 1,
      spell4_id: 1,
      caster_guid: ctx.player,
      duration: 0,
      proc: %{trigger: -1, spell4_id: spell4}
    }

    :sys.replace_state(Instance.via_tuple(elem(ctx.zone, 0), elem(ctx.zone, 1)), fn state ->
      update_in(state.player_info[ctx.player].auras, fn auras ->
        auras |> Auras.add(aura, System.monotonic_time(:millisecond)) |> elem(0)
      end)
    end)
  end

  defp settle(ctx, health) do
    Process.sleep(800)

    case health(ctx) do
      ^health -> :ok
      lower -> settle(ctx, lower)
    end
  end

  defp health(ctx), do: creature(ctx.zone, ctx.mob).entity.health

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp deadline(ctx, rank), do: Map.fetch!(info(ctx).caster.cooldowns, rank)

  defp aura_spells(ctx),
    do: Enum.map(Map.values(Map.get(info(ctx), :auras) || %{}), & &1.spell4_id)

  defp fire(auras, trigger, spell4, at) do
    source = %{spell4_id: spell4, root_spell4_id: 0}
    {auras, _events, casts} = Procs.fire(auras, trigger, @me, @foe, at, source: source)
    assert Enum.all?(casts, &match?({@me, %{target_id: @me}}, &1))
    {auras, for({_, request} <- casts, do: request.spell4_id)}
  end

  # The auras 69487 puts on the Engineer, from the client's rows.
  defp cdr_auras do
    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @cdr_proc, user_initiated: false}, engineer(), 0)

    {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    {_caster, actions} = Caster.execute(caster, id, engineer(), delay, world())

    auras =
      for {:apply_aura, @me, aura} <- actions, reduce: %{} do
        auras -> auras |> Auras.add(aura, 0) |> elem(0)
      end

    assert Enum.sort(for {_, a} <- auras, do: a.effect_id) == [174_297, 228_626]
    auras
  end

  defp engineer do
    %{
      guid: @me,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(2, 50),
      alive?: true,
      class: 2,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp world do
    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end
end
