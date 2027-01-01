defmodule BezgelorWorld.Spell.DamageInterruptsTest.Hurt do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx), do: [{:spawn, creature_id, position}]
  def on_signal(:hurt, amount, _ctx), do: [{:hurt, :players, amount, nil}]
  def on_signal(:cast, {creature, spell, player}, _ctx), do: [{:cast, creature, spell, player}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Spell.DamageInterruptsTest do
  @moduledoc """
  Damage ends a cast whose spell damage interrupts (Spell4 propertyFlags 0x8; GitHub #2567: the use of
  a quest object ran on while the player was hit). The client's "No Interrupt on Damage" activations lack the bit.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.{Caster, CastMethod}
  alias BezgelorWorld.Spell.DamageInterruptsTest.Hurt

  # Generic Quest Spell - Activating (0x208), and its copy "2s Activate Non Interrupt" (0x200): 2 s each.
  @activating 116
  @non_interrupt 47_134
  @unit %{guid: 1, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, level: 10}

  test "the flag is on the common activations, not on those named for lacking it" do
    # Instant Activate, + Busy, 2 sec Activate, Freeing Prisoner.
    for id <- [1817, 34_512, 31_722, @activating, 566],
        do: assert(CastMethod.damage_interrupted?(%{id: id}), "#{id}")

    named =
      [30_110, 35_444, 40_139, 42_384, 42_551, 44_160, 46_241, 46_710, @non_interrupt] ++
        [47_330, 47_331, 47_401, 48_412, 48_619, 49_243, 78_088, 80_339, 82_119]

    for id <- named, do: refute(CastMethod.damage_interrupted?(%{id: id}), "#{id}")
  end

  describe "a cast" do
    defp activation(spell4_id),
      do: %{spell4_id: spell4_id, target_id: 77, user_initiated: false, activate_unit: 77}

    defp started(spell4_id) do
      {caster, actions} = Caster.cast(Caster.new(), activation(spell4_id), @unit, 0)
      {:schedule, _, id} = List.last(actions)
      {caster, id}
    end

    test "ends with DamageInterrupts while its bar runs" do
      {caster, id} = started(@activating)
      {caster, actions} = Caster.damaged(caster, 1, 1_000)
      refute Caster.casting?(caster)
      assert [{:to_caster, :server_spell_interrupted1, data} | _] = actions
      assert interrupted(data) == {id, 0x13}
      assert {_, []} = Caster.execute(caster, id, @unit, 2_000)
    end

    test "goes on when its spell is one damage does not interrupt" do
      {caster, id} = started(@non_interrupt)
      assert {^caster, []} = Caster.damaged(caster, 1, 1_000)
      assert Map.has_key?(caster.pending, id)
    end

    test "goes on once its bar is over (the wait for an effect's delay)" do
      {caster, _id} = started(@activating)
      assert {^caster, []} = Caster.damaged(caster, 1, 2_000)
    end

    # Activate spell of the Communications Relay 27991: a window, and the mark (0x208).
    test "whose window is open ends for the caster and the watchers, and a late answer does nothing" do
      {caster, _} = Caster.cast(Caster.new(), activation(47_056), @unit, 0)
      assert [{id, %{csi: :waiting}}] = Map.to_list(caster.pending)
      {caster, _} = Caster.client_side_interaction(caster, id, :started, @unit, 500)

      {caster, actions} = Caster.damaged(caster, 1, 9_000)
      refute Caster.casting?(caster)

      assert [
               {:to_caster, :server_spell_interrupted1, own},
               {:to_others, :server_spell_interrupted1, others}
             ] = actions

      assert interrupted(own) == {id, 0x13}
      # (CasterMovement: the client ends another unit's telegraphs for no other result)
      assert interrupted(others) == {id, 0x22}
      assert {^caster, []} = Caster.client_side_interaction(caster, id, :succeeded, @unit, 9_100)
    end

    test "leaves the player's other casts alone" do
      {caster, id} = started(@non_interrupt)
      other = %{caster.pending[id] | spell4: %{caster.pending[id].spell4 | id: @activating}}
      caster = %{caster | pending: Map.put(caster.pending, id + 1, other)}

      assert {%{pending: left}, [{:to_caster, _, data} | _]} = Caster.damaged(caster, 1, 1_000)
      assert interrupted(data) == {id + 1, 0x13}
      assert Map.keys(left) == [id]
    end
  end

  # The mark by kind of cast: what the release note names, and what it says goes on.
  describe "the mark" do
    test "is on the battlegrounds' captures, the Recall button's spells, eating and the slow resurrections" do
      # 38404 the captures; 8568, 38408 Recall and Recall: House; 70864, 70865 the Transmat teleports; 82373 Eat.
      for id <- [38_404, 8_568, 38_408, 70_864, 70_865, 82_373],
          do: assert(CastMethod.damage_interrupted?(%{id: id}), "#{id}")
    end

    # Movement does not break these either (0x18020001): the way out for a player who is stuck.
    test "is not on the spells of the Stuck window" do
      for id <- [49_881, 49_882, 52_577, 53_455],
          do: refute(CastMethod.damage_interrupted?(%{id: id}), "#{id}")
    end

    # The slow resurrections (8 s) are cast from the class's own button, not learned by level.
    test "is on the slow resurrections and on no ability a class learns by level" do
      for id <- [30_330, 32_935, 39_079, 42_838, 42_839, 42_840],
          do: assert(CastMethod.damage_interrupted?(%{id: id}), "#{id}")

      for class <- [1, 2, 3, 4, 5, 7] do
        learned = BezgelorData.Store.get_class_spell_levels(class)
        assert learned != []

        for %{spell4Id: id} <- learned,
            do: refute(CastMethod.damage_interrupted?(%{id: id}), "class #{class}: #{id}")
      end
    end
  end

  describe "the Burning Torch of Fiery Distraction (3886)" do
    @quest 3886
    # Its activate spell is 1817 with the unit's 2 s bar.
    @torch 13_630
    @at {10.0, 0.0, 10.0}

    setup do
      id = 76_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 0,
        objectives: [0, 0],
        reset: nil
      })

      zone = start_zone(scripts: [{:map, :all, Hurt, nil}])
      Instance.scripts(zone, {:signal_maps, :spawn, {@torch, @at}})

      guid =
        enter(zone, connection(),
          id: id,
          position: {11.0, 0.0, 10.0},
          character: [level: 6],
          health: 10_000
        )

      assert %{} =
               torch = eventually(fn -> List.first(creatures_of(zone, @torch, @at)) end, 3_000)

      {:ok, id: id, zone: zone, guid: guid, torch: torch.entity.guid}
    end

    defp progress(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

    test "a hit during the bar stops it, and the torch is not taken", ctx do
      Instance.activate_unit(ctx.zone, ctx.guid, ctx.torch, :cast, 7)
      await_packet(:server_spell_confirm_cast, 3_000)
      Instance.scripts(ctx.zone, {:signal_maps, :hurt, 100})

      {_cast, result} = interrupted(await_packet(:server_spell_interrupted1, 3_000))
      assert result == 0x13
      refute eventually(fn -> hd(progress(ctx.id)) == 1 end, 2_500)

      # Unhurt, the next press takes it.
      Instance.activate_unit(ctx.zone, ctx.guid, ctx.torch, :cast, 8)
      assert eventually(fn -> hd(progress(ctx.id)) == 1 end, 5_000), inspect(progress(ctx.id))
    end
  end

  describe "damage over time" do
    # Spell4 2257: a tick every 2 s for 8 s, no hit with it. The caster is a passive 5468.
    @bleed 2_257
    @bleeder 5_468
    # Recall, 10 s.
    @recall 8_568

    test "ends a cast begun after it landed, with its next tick" do
      zone = start_zone(scripts: [{:map, :all, Hurt, nil}])
      player = enter(zone, connection(), id: 9_119, position: @at, health: 100_000)
      Instance.scripts(zone, {:signal_maps, :spawn, {@bleeder, {12.0, 0.0, 10.0}}})
      creature = eventually(fn -> List.first(creatures_of(zone, @bleeder, @at)) end, 3_000)
      Instance.scripts(zone, {:signal_maps, :cast, {creature.entity.guid, @bleed, player}})
      assert eventually(fn -> bleeding?(zone, player) end, 5_000), "the bleed did not land"

      Instance.cast_spell(zone, player, %{spell4_id: @recall, target_id: 0, client_cast_id: 3})
      await_spell_start(@recall)
      {_cast, result} = interrupted(await_packet(:server_spell_interrupted1, 5_000))
      assert result == 0x13
    end

    defp bleeding?(zone, player),
      do: Enum.any?(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == @bleed))
  end

  # ServerSpellInterrupted1: {cast id, CastResult}.
  defp interrupted(data) do
    alias BezgelorProtocol.PacketReader
    {:ok, id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    {id, result}
  end
end
