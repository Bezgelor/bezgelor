defmodule BezgelorWorld.Combat.CreatureTetherAnchorZoneTest do
  @moduledoc """
  An unscripted creature's Tether whose CCStateAdditionalData row names an anchor unit places that
  unit, and the player is held to it, not to the creature (`BezgelorWorld.Zone.TetherAnchors`).

  The Algoroc Shoveljaw Boulderback (Creature2 2409) casts Loftite Lob (Spell4 53275, a 1.5 s cast,
  a client missile at 30 m/s): a 20 s Tether whose row 146 names the Loftite Tether (Creature2
  51942) and an 8 m length; its tooltip says "Destroy the tether object to free yourself". The
  server placed no such unit and anchored the leash on the Boulderback, whose position the
  player's client keeps the player within (height included): a Boulderback that dug in took the
  player under the ground (Discord report, 2026-12-07). Now the Loftite Tether stands where the lob
  lands on the player, the leash is measured from it, and it goes with the tether: when it is
  destroyed, when the 20 s are up, when the Boulderback dies or stops fighting, and when the player
  dies or leaves.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ServerEntityCCTetherUnit, ServerSpellStart}
  alias BezgelorWorld.Spell.Tether
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Instance, TetherAnchors}

  @boulderback 2409
  @loftite_lob 53_275
  @loftite_tether 51_942
  @cc_tether 20
  # "CC - Tether - Beam - Default Tether CC Visual": the line from the anchor to the player.
  @tether_beam 47_447
  # The Levian Bay Exile Warbot (25992): Sock 'Em (58550, instant), anchored on Creature2 54888.
  @warbot 25_992
  @sock_em 58_550
  @sock_em_anchor 54_888

  @pos {1000.0, 10.0, 1000.0}

  setup do
    # A creature's cast goes to the players who have the creature (player views, on from 1.2.1); this test's
    # connection is no viewer, so it sees the whole zone, as the test was written (range 0).
    previous_view = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, range: 0.0)

    packet_log(false)
    {zone, world_id} = start_zone()

    CreatureAbilities.put_index(%{
      @boulderback => {:designed, [@loftite_lob]},
      @warbot => {:designed, [@sock_em]}
    })

    on_exit(fn ->
      if previous_view,
        do: Application.put_env(:bezgelor_world, :player_view, previous_view),
        else: Application.delete_env(:bezgelor_world, :player_view)

      CreatureAbilities.reload()
    end)

    {:ok, zone: zone, world_id: world_id}
  end

  defp now, do: System.monotonic_time(:millisecond)

  # A player and a creature 4 m in front of them; the creature's ability comes up at once.
  defp fight(ctx, creature_id \\ @boulderback, spell \\ @loftite_lob) do
    player = enter_player(ctx.zone, 1, position: @pos, health: 1_000_000, level: 8)

    creature =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0),
        creature_id: creature_id,
        health: 1_000_000,
        level: 8
      )

    view(creature, zone_state(ctx.zone).player_info[player].connection)
    flush_sent()

    :ok =
      Instance.update_creature(
        ctx.zone,
        creature,
        &Map.put(&1, :ability_ready, %{spell => now() - 1})
      )

    Instance.creature_enter_combat(ctx.zone, creature, player)
    {player, creature}
  end

  defp tether_auras(zone, player) do
    state = zone_state(zone)

    for {_, a} <- Map.get(state.player_info[player], :auras) || %{},
        a[:cc_state] == @cc_tether,
        not BezgelorWorld.Spell.Auras.expired?(a, now()),
        do: a
  end

  defp anchors(zone, creature_id) do
    for {guid, c} <- zone_state(zone).zone_creatures.creatures,
        c.entity.creature_id == creature_id,
        do: guid
  end

  defp tethered(ctx, player, timeout \\ 12_000) do
    eventually(
      fn -> match?([_], tether_auras(ctx.zone, player)) end,
      timeout,
      "the player was never tethered"
    )

    [aura] = tether_auras(ctx.zone, player)
    aura
  end

  test "the data: each of the 19 listed creatures' tethers names an anchor unit the server places" do
    # The shipped lists, not this module's.
    CreatureAbilities.reload()

    pairs =
      for {id, {_, spells}} <- CreatureAbilities.index(),
          spell <- spells,
          Tether.anchor_creature(spell) > 0,
          do: {id, spell}

    assert length(Enum.uniq_by(pairs, &elem(&1, 0))) == 19

    for {id, spell} <- pairs do
      anchor = Tether.anchor_creature(spell)

      assert {:ok, _} = BezgelorData.get_creature(anchor),
             "creature #{id}: anchor #{anchor} of #{spell} is no Creature2"

      {:ok, s} = Store.get(:spells, spell)

      refute CreatureAbilityRotation.anchor_missing?(s),
             "creature #{id}: #{spell} is held back for its anchor"
    end

    assert Tether.anchor_creature(@loftite_lob) == @loftite_tether
    assert Tether.anchor_creature(@sock_em) == @sock_em_anchor
    # Tether Mine's 38861 names none: it stays anchored on its trap.
    assert Tether.anchor_creature(38_861) == 0
  end

  test "the Shoveljaw Boulderback casts Loftite Lob again" do
    casts =
      for a <-
            CreatureAbilityRotation.for_creature(
              @boulderback,
              CreatureCombat.auto_attacks(@boulderback)
            ),
          do: a.spell4_id

    assert @loftite_lob in casts
  end

  @tag timeout: 60_000
  test "Loftite Lob places one Loftite Tether where it lands, and the player is held to it",
       ctx do
    {player, boulderback} = fight(ctx)
    aura = tethered(ctx, player)

    assert [anchor] = anchors(ctx.zone, @loftite_tether)
    assert %{anchor_id: ^anchor, length: 8.0, anchor_position: at} = aura.tether
    refute aura.tether.anchor_id == boulderback
    # Where the lob landed: on the player, not on the Boulderback.
    assert at == player(ctx.zone, player).position
    assert creature(ctx.zone, anchor).entity.position == at

    # The client is told the anchor is the Loftite Tether (ServerEntityCCTetherUnit, one uint32).
    tether_op = ServerEntityCCTetherUnit.opcode()
    units = for {^tether_op, <<unit::little-32, _::bits>>} <- collect(300, 1), do: unit
    assert anchor in units
    refute boulderback in units

    # A unit the player can destroy: not passive to damage, not invulnerable, not friendly.
    a = creature(ctx.zone, anchor)
    refute get_in(a, [Access.key(:script_flags, %{}), :invulnerable])
    assert a.entity.health > 0
    # Its table faction (Creature2 51942: 218), not friendly to the player.
    assert a.entity.faction == 218
    refute BezgelorWorld.Faction.disposition(a.entity.faction, 166) == :friendly
    # It does not fight: passive, it stands, no swing.
    assert %{passive: true, stationary: true} = a.script_flags
    assert a.auto_attack == false
  end

  # The line from the player to the anchor. Nothing the tether sends draws it: CCStates row 20 (Tether)
  # has no visual effects, the client's CC handler (0x14045de60, case 0x14) only sets the length, and
  # Loftite Lob's visual group 12117 and client missile 7327 are the lob. "CC - Tether - Beam - Default
  # Tether CC Visual" (Spell4 47447: one Fluff row, until removed; client missile 6738, a beam
  # Tether_Beam_01_BLU.m3 from the caster to its primary target) is the line: cast from the anchor at the
  # player, the client draws it at the Go (owner's retest W3, 2026-12-08: "tethered but saw no line").
  @tag timeout: 60_000
  test "the Loftite Tether casts the tether line at the player, and the line goes with the tether",
       ctx do
    {player, boulderback} = fight(ctx)
    _ = tethered(ctx, player)
    [anchor] = anchors(ctx.zone, @loftite_tether)

    start_op = ServerSpellStart.opcode()
    starts = for {^start_op, data} <- collect(500, 1), do: spell_start(data)
    assert {@tether_beam, anchor, player} in starts, "no line cast: #{inspect(starts)}"
    refute {@tether_beam, boulderback, player} in starts

    # The line lasts as the tether does: destroying the anchor takes it off the player.
    assert [_] = beam_auras(ctx.zone, player, anchor)
    Instance.damage_creature(ctx.zone, anchor, player, 10_000_000)

    eventually(
      fn -> beam_auras(ctx.zone, player, anchor) == [] end,
      3_000,
      "the line outlived the tether"
    )
  end

  @tag timeout: 60_000
  test "the line's spell is a switch: 0 casts none", ctx do
    Application.put_env(:bezgelor_world, :tether_beam_spell, 0)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :tether_beam_spell) end)

    {player, _boulderback} = fight(ctx)
    _ = tethered(ctx, player)

    start_op = ServerSpellStart.opcode()
    starts = for {^start_op, data} <- collect(500, 1), do: spell_start(data)
    refute Enum.any?(starts, &match?({@tether_beam, _, _}, &1))
  end

  defp spell_start(payload) do
    r = PacketReader.new(payload)
    {:ok, _cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 16)
    {:ok, target, _} = PacketReader.read_bits(r, 32)
    {spell4, caster, target}
  end

  defp beam_auras(zone, player, anchor) do
    for {_, a} <- Map.get(zone_state(zone).player_info[player], :auras) || %{},
        a[:spell4_id] == @tether_beam,
        a[:caster_guid] == anchor,
        do: a
  end

  @tag timeout: 60_000
  test "the Boulderback digging or moving does not move the leash: its origin stays at the anchor",
       ctx do
    {player, boulderback} = fight(ctx)
    aura = tethered(ctx, player)
    {_, y, _} = origin = aura.tether.anchor_position

    # The Boulderback goes down into the ground and away.
    {bx, by, bz} = creature(ctx.zone, boulderback).entity.position

    :ok =
      Instance.update_creature(ctx.zone, boulderback, fn c ->
        %{c | entity: %{c.entity | position: {bx + 5.0, by - 12.0, bz + 5.0}}}
      end)

    Process.sleep(600)
    [aura] = tether_auras(ctx.zone, player)
    assert aura.tether.anchor_position == origin
    assert elem(aura.tether.anchor_position, 1) == y
    [anchor] = anchors(ctx.zone, @loftite_tether)
    assert creature(ctx.zone, anchor).entity.position == origin
  end

  @tag timeout: 60_000
  test "destroying the Loftite Tether frees the player", ctx do
    {player, _boulderback} = fight(ctx)
    _ = tethered(ctx, player)
    [anchor] = anchors(ctx.zone, @loftite_tether)

    Instance.damage_creature(ctx.zone, anchor, player, 10_000_000)

    eventually(
      fn -> tether_auras(ctx.zone, player) == [] end,
      3_000,
      "the tether outlived its anchor"
    )

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) == [] end,
      3_000,
      "the dead anchor stayed"
    )
  end

  @tag timeout: 60_000
  test "the tether running out takes the anchor away", ctx do
    {player, _boulderback} = fight(ctx)
    _ = tethered(ctx, player)
    assert [_] = anchors(ctx.zone, @loftite_tether)

    # Its 20 s are up.
    :sys.replace_state(Instance.via_tuple(elem(ctx.zone, 0), 1), fn state ->
      update_in(state.player_info[player].auras, fn auras ->
        Map.new(auras, fn {k, a} ->
          {k, if(a[:cc_state] == @cc_tether, do: %{a | expires_at: now() - 1}, else: a)}
        end)
      end)
    end)

    eventually(
      fn -> tether_auras(ctx.zone, player) == [] end,
      3_000,
      "the tether did not run out"
    )

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) == [] end,
      3_000,
      "the anchor outlived its tether"
    )
  end

  @tag timeout: 60_000
  test "the Boulderback's death ends the tether and takes the anchor away", ctx do
    {player, boulderback} = fight(ctx)
    _ = tethered(ctx, player)

    Instance.damage_creature(ctx.zone, boulderback, player, 10_000_000)

    eventually(
      fn -> tether_auras(ctx.zone, player) == [] end,
      3_000,
      "the tether outlived its caster"
    )

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) == [] end,
      3_000,
      "the anchor outlived its caster"
    )
  end

  @tag timeout: 60_000
  test "the Boulderback leaving the fight ends the tether and takes the anchor away", ctx do
    {player, boulderback} = fight(ctx)
    _ = tethered(ctx, player)

    :ok =
      Instance.update_creature(ctx.zone, boulderback, fn c ->
        %{c | ai: %{c.ai | state: :idle}}
      end)

    eventually(
      fn -> tether_auras(ctx.zone, player) == [] end,
      3_000,
      "the tether outlived the fight"
    )

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) == [] end,
      3_000,
      "the anchor outlived the fight"
    )
  end

  @tag timeout: 60_000
  test "the player's death takes the anchor away", ctx do
    {player, _boulderback} = fight(ctx)
    _ = tethered(ctx, player)
    assert [_] = anchors(ctx.zone, @loftite_tether)

    :ok = Instance.update_entity(ctx.zone, player, &%{&1 | health: 0})

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) == [] end,
      3_000,
      "the anchor outlived the player"
    )

    assert TetherAnchors.anchors(zone_state(ctx.zone)) == %{}
  end

  @tag timeout: 60_000
  test "the player leaving the zone takes the anchor away", ctx do
    {player, _boulderback} = fight(ctx)
    _ = tethered(ctx, player)
    assert [_] = anchors(ctx.zone, @loftite_tether)

    {:ok, _} = Instance.leave(ctx.zone, player)

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) == [] end,
      3_000,
      "the anchor outlived the player"
    )
  end

  test "a player leaving the zone takes their anchor away" do
    state = %{
      tether_anchors: %{77 => %{player: 5, caster: 9, creature_id: @loftite_tether}},
      zone_creatures: BezgelorWorld.Zone.Creatures.new(1)
    }

    state = TetherAnchors.left(state, 5)
    assert TetherAnchors.anchors(state) == %{}
  end

  @tag timeout: 90_000
  test "a second Loftite Lob does not stack anchors: one Loftite Tether at a time", ctx do
    {player, boulderback} = fight(ctx)
    _ = tethered(ctx, player)
    [first] = anchors(ctx.zone, @loftite_tether)

    # The ability comes up again at once.
    :ok =
      Instance.update_creature(ctx.zone, boulderback, fn c ->
        c
        |> Map.put(:ability_ready, %{@loftite_lob => now() - 1})
        |> Map.put(:ability_last_at, nil)
      end)

    eventually(
      fn -> anchors(ctx.zone, @loftite_tether) not in [[], [first]] end,
      12_000,
      "no second lob"
    )

    Process.sleep(300)
    assert [second] = anchors(ctx.zone, @loftite_tether)
    assert [%{tether: %{anchor_id: ^second}}] = tether_auras(ctx.zone, player)
    assert map_size(TetherAnchors.anchors(zone_state(ctx.zone))) == 1
  end

  @tag timeout: 60_000
  test "another creature's tether places its own anchor (the Exile Warbot's Sock 'Em)", ctx do
    {player, warbot} = fight(ctx, @warbot, @sock_em)
    aura = tethered(ctx, player)
    assert [anchor] = anchors(ctx.zone, @sock_em_anchor)
    assert aura.tether.anchor_id == anchor
    refute aura.tether.anchor_id == warbot
  end

  test "Loftite Lob is not held back" do
    {:ok, lob} = Store.get(:spells, @loftite_lob)
    refute CreatureAbilityRotation.anchor_missing?(lob)

    refute @loftite_lob in CreatureAbilityRotation.held_back(
             @boulderback,
             CreatureCombat.auto_attacks(@boulderback)
           )
  end

  test "/c creature tether with no argument reports the tethers" do
    assert [line] = TetherAnchors.run([], %{character_name: "Staff"})
    assert line =~ "Creature tethers"
  end
end
