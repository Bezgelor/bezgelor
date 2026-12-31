defmodule BezgelorWorld.Spell.LastingFieldTest do
  @moduledoc """
  The fields of the classes whose rows only last (`GroundField.lasting_field/1`) are for who stands in them: who leaves
  loses the row, who comes in gets it for the time left, and the area stays where it was laid. Energy Auger (text 263097):
  "create a ... field for 3s ... Allies in the field gain" its speed, Spell4 82830. Its lane is TelegraphDamage 15448,
  4.25 m wide and 29 m long from 1 m ahead of the Engineer; a unit whose body (hit radius 1 m) touches it is in it.
  Also the fields that pulse at foes beside it (ChanneledField): they stay where they were laid too.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.GroundField
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @engineer 17_311
  @ally 17_320
  @centre {1000.0, 10.0, 1000.0}
  @speed 82_830
  @tiers [t0: 34_426, t4: 54_757, t8: 54_761]
  @t0 34_426
  @bruiserbot 27_082
  @nerve_induction 88_169
  @mind_over_body 54_912
  @annihilation_field 41_624
  @foe_health 1_000_000_000

  # `ahead` of the centre and `aside` to the right of someone who faces yaw 0 there.
  defp at(ahead, aside),
    do: @centre |> ahead(0.0, ahead) |> Telegraph.point_for_telegraph(0.0, aside)

  defp engineer(zone, opts \\ []),
    do:
      enter_player(
        zone,
        @engineer,
        Keyword.merge(
          [class: 2, level: 50, health: 1_000_000, position: @centre, report: false],
          opts
        )
      )

  defp ally(zone, n, position),
    do: enter_player(zone, @ally + n, level: 50, position: position, report: false)

  defp auras(zone, guid, spell4_id) do
    held =
      case zone_state(zone).player_info[guid] do
        %{} = info -> info
        nil -> creature(zone, guid)
      end

    for {_id, %{spell4_id: ^spell4_id} = aura} <- Map.get(held, :auras, %{}), do: aura
  end

  # (its movement speed row, property 100: the Engineer has a row of the spell for the looks as well)
  defp speed(zone, guid),
    do: for(%{modifier: %{property: 100}} = aura <- auras(zone, guid, @speed), do: aura)

  defp fast?(zone, guid), do: speed(zone, guid) != []

  # The ServerSpellGo entries that give the unit the speed row (217926), with the time each says is left.
  defp given(packets, guid) do
    for {:server_spell_go, bin} <- packets,
        go = Decode.go(bin),
        target <- go.targets,
        target.unit_id == guid,
        effect <- target.effects,
        effect.spell4_effect_id == 217_926,
        do: %{cast: go.server_unique_id, left: effect.time_remaining}
  end

  # What the client is told of `cast` on the unit, in order.
  defp told(packets, cast, guid) do
    Enum.flat_map(packets, fn
      {:server_spell_go, _} = go ->
        for %{cast: ^cast} <- given([go], guid), do: :given

      {:server_spell_buff_remove, <<^cast::little-32, n::little-32, rest::binary>>} ->
        for <<id::little-32 <- binary_part(rest, 0, 4 * n)>>, id == guid, do: :removed

      {:server_spell_buff_remove_single, _} ->
        [:removed_single]

      _ ->
        []
    end)
  end

  # (one that walks is where its move has it, whatever its entity's position says)
  defp put_creature(zone, guid, position),
    do:
      :ok =
        Instance.update_creature(
          zone,
          guid,
          &(&1 |> Map.delete(:move) |> put_in([:entity, Access.key(:position)], position))
        )

  describe "the rule" do
    test "is for the class fields whose rows only last, and says whom they are for" do
      side = fn id ->
        {:ok, spell4} = Store.get(:spells, id)
        GroundField.lasting_field(spell4)
      end

      assert side.(@speed) == :allies
      assert side.(@nerve_induction) == :foes

      # Those drawn on a unit: Mind Over Body's two, and Defense Grid, which stands by a rule of its own.
      for id <- [@mind_over_body, 71_011, 54_475, 57_685],
          do: assert(side.(id) == nil, "Spell4 #{id}")

      # A field that ticks (Unsteady Miasma), those for their Esper alone (Locus of Power, Mental Prowess), a buff round
      # its caster (Soldier's March), and the lane that pulses at foes.
      for id <- [41_491, 87_948, 82_388, 59_779, 34_458],
          do: assert(side.(id) == nil, "Spell4 #{id}")
    end
  end

  describe "Energy Auger's lane" do
    for {tier, spell4_id} <- @tiers do
      test "#{tier}: an ally whose body touches it is fast, one just outside is not" do
        inside = [{15.0, 3.0}, {15.0, -3.0}, {30.9, 0.0}, {0.1, 0.0}]
        outside = [{15.0, 3.25}, {15.0, -3.25}, {31.1, 0.0}, {-0.1, 0.0}]

        # (each kind in a cast of its own: the spell takes five units, the Engineer among them)
        for {places, taken} <- [{inside, inside}, {outside, []}] do
          {zone, _} = start_zone()
          engineer = engineer(zone)

          placed =
            for {{ahead, aside} = place, n} <- Enum.with_index(places),
                do: {place, ally(zone, n, at(ahead, aside))}

          cast(zone, engineer, {:spell4, unquote(spell4_id)})
          eventually(fn -> fast?(zone, engineer) end)
          Process.sleep(400)
          assert for({place, guid} <- placed, fast?(zone, guid), do: place) == taken
        end
      end
    end

    test "the Engineer who cast it touches its near end, whichever way they face" do
      for yaw <- [0.0, 0.3, 1.0, 1.5708, 2.5, 3.1, -0.7, -2.2] do
        {zone, _} = start_zone()
        engineer = engineer(zone, yaw: yaw)
        cast(zone, engineer, {:spell4, @t0})

        eventually(
          fn -> fast?(zone, engineer) end,
          1_500,
          "facing #{yaw} the Engineer has no speed"
        )
      end
    end

    test "who walks out loses the speed, who walks in gets it, and it ends for both with the field" do
      {zone, _} = start_zone()
      engineer = engineer(zone)

      [stays, leaves, comes] =
        for {n, aside} <- [{1, 0.0}, {2, 1.0}, {3, 8.0}], do: ally(zone, n, at(10.0, aside))

      cast(zone, engineer, {:spell4, @t0})
      eventually(fn -> fast?(zone, stays) and fast?(zone, leaves) end)
      refute fast?(zone, comes)
      [laid] = speed(zone, stays)

      move(zone, leaves, at(10.0, 4.0))
      move(zone, comes, at(10.0, -1.0))

      eventually(
        fn -> not fast?(zone, leaves) end,
        1_000,
        "the ally who left the lane kept the speed"
      )

      eventually(
        fn -> fast?(zone, comes) end,
        1_000,
        "the ally who came into the lane got no speed"
      )

      assert System.monotonic_time(:millisecond) < laid.expires_at,
             "the field was over before the ally lost the speed"

      assert fast?(zone, stays)
      [came] = speed(zone, comes)
      assert_in_delta came.expires_at, laid.expires_at, 100

      eventually(
        fn -> not fast?(zone, stays) and not fast?(zone, comes) end,
        4_000,
        "the speed outlasts the field"
      )

      eventually(fn -> zone_state(zone).player_info[engineer].caster.finishing == %{} end)
    end

    test "it stays where it was laid when the Engineer turns and walks off, and takes them back in" do
      {zone, _} = start_zone()
      engineer = engineer(zone)
      in_lane = ally(zone, 1, at(10.0, 0.0))
      beside = ally(zone, 2, at(0.0, 12.0))
      cast(zone, engineer, {:spell4, @t0})
      eventually(fn -> fast?(zone, in_lane) and fast?(zone, engineer) end)

      # They face the ally beside the lane now.
      move(zone, engineer, at(0.0, 5.0), Telegraph.angle_to(at(0.0, 5.0), at(0.0, 12.0)))
      eventually(fn -> not fast?(zone, engineer) end, 1_000, "the lane went with the Engineer")
      assert fast?(zone, in_lane)
      refute fast?(zone, beside)
      move(zone, engineer, at(5.0, 0.0))

      eventually(
        fn -> fast?(zone, engineer) end,
        1_000,
        "the Engineer who came back got no speed"
      )
    end

    test "the client is told once: nothing while the ally stands in it, one removal on leaving, one Go on return" do
      {zone, _} = start_zone()
      engineer = engineer(zone)
      ally = enter_player(zone, @ally + 1, level: 50, position: at(10.0, 0.0))
      cast(zone, engineer, {:spell4, @t0})
      eventually(fn -> fast?(zone, ally) end)
      Process.sleep(100)
      assert [%{cast: cast, left: 3_000}] = given(collect(0, @ally + 1), ally)

      # (three looks)
      Process.sleep(750)
      assert told(collect(0, @ally + 1), cast, ally) == []

      move(zone, ally, at(10.0, 9.0))
      eventually(fn -> not fast?(zone, ally) end, 1_000)
      Process.sleep(300)
      assert told(collect(0, @ally + 1), cast, ally) == [:removed]

      move(zone, ally, at(10.0, 0.0))
      eventually(fn -> fast?(zone, ally) end, 1_000)
      [aura] = speed(zone, ally)
      left = aura.expires_at - System.monotonic_time(:millisecond)
      Process.sleep(300)
      packets = collect(0, @ally + 1)
      assert [%{cast: ^cast, left: shown}] = given(packets, ally)
      assert told(packets, cast, ally) == [:given]
      assert_in_delta shown, left, 150
      assert shown < 2_300
    end

    # Each Engineer's is an aura of its own.
    test "who leaves one of two Engineers' lanes keeps the speed of the other" do
      {zone, _} = start_zone()
      engineer = engineer(zone)

      other =
        enter_player(zone, @ally + 7,
          class: 2,
          level: 50,
          position: at(10.0, 9.0),
          yaw: 1.5708,
          report: false
        )

      lane = Telegraph.point_for_telegraph(at(10.0, 9.0), 1.5708 + :math.pi() / 2, 9.0)
      ally = ally(zone, 1, lane)
      cast(zone, engineer, {:spell4, @t0})
      cast(zone, other, {:spell4, @t0})
      both = eventually(fn -> match?([_, _], speed(zone, ally)) && speed(zone, ally) end)
      assert Enum.sort(Enum.map(both, & &1.caster_guid)) == Enum.sort([engineer, other])

      # Out of the first lane by the side, along the second.
      {x, y, z} = lane
      {ox, _, oz} = at(10.0, 9.0)
      move(zone, ally, {x + (ox - x) * 5 / 9, y, z + (oz - z) * 5 / 9})
      eventually(fn -> match?([%{caster_guid: ^other}], speed(zone, ally)) end, 1_000)
    end

    test "nobody in it at the press: the first to walk in gets the speed" do
      {zone, _} = start_zone()
      engineer = engineer(zone)
      comes = ally(zone, 1, at(10.0, 8.0))
      cast(zone, engineer, {:spell4, @t0})
      eventually(fn -> fast?(zone, engineer) end)
      move(zone, engineer, at(-10.0, 0.0))
      eventually(fn -> not fast?(zone, engineer) end, 1_000)
      move(zone, comes, at(10.0, 0.0))
      eventually(fn -> fast?(zone, comes) end, 1_000)
    end

    test "a foe in it gets no speed" do
      {zone, world} = start_zone()
      engineer = engineer(zone)
      foe = spawn_creature(world, at(10.0, 0.0), level: 50, health: @foe_health)
      ally = ally(zone, 1, at(12.0, 0.0))
      cast(zone, engineer, {:spell4, @t0})
      eventually(fn -> fast?(zone, ally) end)

      for _ <- 1..6 do
        Process.sleep(100)
        refute fast?(zone, foe)
      end
    end

    test "the Engineer's bot is an ally: fast in the lane, not beside it" do
      {zone, _} = start_zone()
      engineer = engineer(zone)
      cast(zone, engineer, @bruiserbot, engineer)

      bot =
        eventually(fn ->
          List.first(Map.keys(zone_state(zone).player_info[engineer][:pets] || %{}))
        end)

      Process.sleep(1_200)
      put_creature(zone, bot, at(6.0, 0.0))
      cast(zone, engineer, {:spell4, @t0}, 0, 2)
      eventually(fn -> put_creature(zone, bot, at(6.0, 0.0)) && fast?(zone, bot) end)
      eventually(fn -> put_creature(zone, bot, at(6.0, 9.0)) && not fast?(zone, bot) end, 1_000)
    end

    test "its damage reaches as far to the side as the client draws it, not the wider lane of a lost milestone" do
      {zone, world} = start_zone()
      engineer = engineer(zone)

      # (the Snowstalker's hit radius)
      radius = BezgelorWorld.Spell.Unit.hit_radius(11_441)
      edge = 2.125 + radius

      [inside, outside] =
        for aside <- [edge - 0.1, -(edge + 0.2)],
            do:
              {spawn_creature(world, at(15.0, aside), level: 50, health: @foe_health),
               at(15.0, aside)}

      cast(zone, engineer, {:spell4, @t0})

      for _ <- 1..35 do
        for {foe, place} <- [inside, outside], do: put_creature(zone, foe, place)
        Process.sleep(100)
      end

      assert creature(zone, elem(inside, 0)).entity.health < @foe_health

      assert creature(zone, elem(outside, 0)).entity.health == @foe_health,
             "hit by the lane 5.25 m wide"
    end

    # The lane that hurts (34458, a ChanneledField) is drawn at the field's position as well.
    test "its damage stays on the foe in the lane when the Engineer turns to another" do
      {zone, world} = start_zone()
      engineer = engineer(zone)
      stays_on(zone, world, engineer, @t0, at(10.0, 0.0), at(0.0, 12.0))
    end
  end

  test "Annihilation's fields stay where the Medic laid them" do
    {zone, world} = start_zone()
    medic = engineer(zone, class: 4)
    stays_on(zone, world, medic, @annihilation_field, at(6.0, 3.5), at(3.5, 12.0))
  end

  test "Nerve Induction marks the foes who stand in it, not one who has left" do
    {zone, world} = start_zone()
    medic = engineer(zone, class: 4)
    leaves = spawn_creature(world, at(8.0, 0.0), level: 50, health: @foe_health)
    comes = spawn_creature(world, at(40.0, 0.0), level: 50, health: @foe_health)
    marked? = &(auras(zone, &1, @nerve_induction) != [])
    cast(zone, medic, {:spell4, @nerve_induction})
    eventually(fn -> marked?.(leaves) end)
    refute marked?.(comes)

    put_creature(zone, leaves, at(40.0, 0.0))
    put_creature(zone, comes, at(8.0, 0.0))
    eventually(fn -> not marked?.(leaves) end, 1_000, "the foe who left the field kept the mark")
    eventually(fn -> marked?.(comes) end, 1_000, "the foe who came into the field got no mark")
    refute marked?.(medic)
  end

  # Tier 8's two fields (54912 at the ally healed, 71011 at the Esper) are drawn on that unit and go with it, as no unit is
  # placed for them: a field that stayed on the ground would leave the circle the players see. So they keep to the press.
  test "Mind Over Body's circle is on the ally it heals, who keeps its buff on walking off" do
    {zone, _} = start_zone()
    esper = engineer(zone, class: 3)
    healed = ally(zone, 1, at(15.0, 0.0))

    held? =
      &Enum.any?(auras(zone, &1, @mind_over_body), fn a -> a[:modifier][:property] == 163 end)

    cast(zone, esper, {:spell4, 54_904}, healed)
    eventually(fn -> held?.(healed) end)
    move(zone, healed, at(15.0, 20.0))
    Process.sleep(800)
    assert held?.(healed), "the buff stayed behind while the circle went with the ally"
  end

  # `caster` lays the field over the foe at `inside` and turns to the one at `beside`: only the first goes on losing health.
  defp stays_on(zone, world, caster, spell4_id, inside, beside) do
    [in_field, other] =
      for place <- [inside, beside],
          do: spawn_creature(world, place, level: 50, health: @foe_health)

    lost = &(@foe_health - creature(zone, &1).entity.health)
    hold = fn -> put_creature(zone, in_field, inside) && put_creature(zone, other, beside) end
    cast(zone, caster, {:spell4, spell4_id})
    eventually(fn -> lost.(in_field) > 0 end)
    move(zone, caster, @centre, Telegraph.angle_to(@centre, beside))
    Process.sleep(200)
    turned = lost.(in_field)

    for _ <- 1..15 do
      hold.()
      Process.sleep(100)
    end

    assert lost.(other) == 0, "the field turned with its caster"
    assert lost.(in_field) > turned, "the field left the foe who stands in it"
  end
end
