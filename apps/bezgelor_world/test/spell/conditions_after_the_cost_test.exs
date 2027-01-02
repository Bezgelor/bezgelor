defmodule BezgelorWorld.Spell.ConditionsAfterTheCostTest do
  @moduledoc """
  What a spell's rows ask of its caster's resource is asked of what the cast's own cost has left.

  Retail's combat logs, Tier 8 Particle Ejector (56102, 5 Volatility a pulse, more damage "between 30 and 70"): the
  first pulse of a channel had the bonus when it was pressed at 35 or 75 and had not at 80. Tier 8 Flash (59925, one
  Actuator, "an additional shield if you have less than 2 Actuators") gave the shield pressed at 2.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Prerequisite, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @resource 6
  @flash_t6 59_921
  @flash_t8 59_925
  @flash_shield 144_192
  @flash_heals %{59_921 => 144_186, 59_925 => 144_200}
  @ejector_t8 56_102
  @bolt_caster_t8 55_552

  describe "Tier 8 Flash" do
    for {actuators, shield?} <- [{1, true}, {2, true}, {3, false}, {4, false}] do
      test "pressed at #{actuators} Actuators: #{if shield?, do: "heal and shield", else: "the heal alone"}" do
        result = flash(@flash_t8, unquote(actuators))

        assert result.sent_heal?, "the client was sent no heal"

        assert {result.shield > 0, result.sent_shield?} == {unquote(shield?), unquote(shield?)},
               "pressed at #{unquote(actuators)}: shield +#{result.shield}, sent to the client: #{result.sent_shield?}"
      end
    end

    test "without an Actuator it is refused and gives nothing" do
      result = flash(@flash_t8, 0)
      assert result == %{shield: 0, sent_heal?: false, sent_shield?: false}
    end

    test "Tier 6 has no shield, however few are left" do
      result = flash(@flash_t6, 1)
      assert result.sent_heal?
      assert {result.shield, result.sent_shield?} == {0, false}
    end
  end

  describe "the Engineer's range of 30 to 70 Volatility" do
    test "a Tier 8 Particle Ejector pulse is in it pressed at 35 to 75" do
      {inside, outside} = band_rows(@ejector_t8)

      for {volatility, row} <- [
            {30, outside},
            {34, outside},
            {35, inside},
            {70, inside},
            {75, inside},
            {76, outside}
          ] do
        first = List.first(rows_sent(@ejector_t8, volatility, 1_200))

        assert first == row,
               "pressed at #{volatility} Volatility the first pulse was row #{inspect(first)}, not #{row}"
      end
    end

    test "the three shells of a Tier 8 Bolt Caster are in it pressed at 55 to 95" do
      {inside, outside} = band_rows(@bolt_caster_t8)

      for {volatility, row} <- [{50, outside}, {55, inside}, {95, inside}, {96, outside}] do
        assert rows_sent(@bolt_caster_t8, volatility, 2_500) == [row, row, row],
               "pressed at #{volatility} Volatility"
      end
    end
  end

  test "three spells of the game ask for the resource they pay with" do
    asking =
      for effect <- Store.list(:spell4_effects),
          id = Map.get(effect, :prerequisiteIdCasterApply, 0),
          id > 0,
          {:ok, spell4} <- [Store.get(:spells, effect.spellId)],
          not (spell4.description =~ ~r/DEPRECATED|\[TEST\]/),
          class = class(spell4),
          %{vital: vital} <- Vital.costs(spell4.id),
          asks?(id, vital, class),
          uniq: true,
          do: effect.spellId

    assert Enum.sort(asking) == [@bolt_caster_t8, @ejector_t8, @flash_t8]
  end

  defp class(spell4) do
    case Store.get_spell4_base(spell4.base_spell_id) do
      {:ok, %{classIdPlayer: class}} -> class
      _ -> 0
    end
  end

  # Whether the condition's answer hangs on how much of the resource is left.
  defp asks?(id, vital, class) do
    unit = %{
      guid: 1,
      type: :player,
      class: class,
      level: 50,
      health: 1,
      max_health: 1,
      auras: [],
      properties: %{}
    }

    case Vital.canonical(vital, class) do
      {:ok, pool} ->
        0..100
        |> Enum.map(&Prerequisite.met?(id, Map.put(unit, :vitals, %{pool => &1 / 1})))
        |> Enum.uniq()
        |> length() > 1

      :error ->
        false
    end
  end

  defp flash(spell4, actuators) do
    {zone, _world_id} = start_zone()
    medic = enter_player(zone, 1, class: 4, level: 50, position: @pos, health: 100_000)
    put_properties(zone, medic, %{41 => 100_000.0, 35 => 4_000.0, 36 => 4_000.0})
    :ok = Instance.update_entity(zone, medic, &%{&1 | health: 20_000, max_health: 100_000})

    update_info(zone, medic, fn info ->
      # (Hit in a minute's time, so that the shield does not recharge by itself.)
      Map.merge(info, %{
        shield: 1_000,
        shield_hit_at: System.monotonic_time(:millisecond) + 60_000
      })
    end)

    set_resource(zone, medic, actuators)
    shield = info(zone, medic).shield
    flush_sent()
    cast(zone, medic, {:spell4, spell4}, medic)
    # (Seen as the cast goes off: out of combat an Actuator comes back within seconds.)
    if actuators > 0,
      do:
        eventually(
          fn -> resource(zone, medic) == actuators - 1 end,
          1_000,
          "no Actuator was paid"
        )

    rows = sent_rows(collect(900, 1))

    %{
      shield: info(zone, medic).shield - shield,
      sent_heal?: @flash_heals[spell4] in rows,
      sent_shield?: @flash_shield in rows
    }
  end

  # (Each press by a player of its own number: a channel still running in an earlier zone is not counted.)
  defp rows_sent(spell4, volatility, ms) do
    {zone, world_id} = start_zone()
    engineer = enter_player(zone, volatility, class: 2, level: 50, position: @pos)
    target = spawn_creature(world_id, ahead(@pos, 0.0, 6.0), health: 10_000_000)
    put_properties(zone, engineer, %{29 => 0.0, 34 => 0.0, 102 => 0.0, 154 => 0.0})
    set_resource(zone, engineer, volatility)
    flush_sent()
    cast(zone, engineer, {:spell4, spell4}, target)
    {inside, outside} = band_rows(spell4)
    for id <- sent_rows(collect(ms, volatility)), id in [inside, outside], do: id
  end

  # The damage rows {in the range, outside it}: 38897 asks for the range, 38900 for its opposite.
  defp band_rows(spell4) do
    rows = Store.get_spell4_effects(spell4)
    pick = fn id -> Enum.find(rows, &(Map.get(&1, :prerequisiteIdCasterApply) == id)).id end
    {pick.(38_897), pick.(38_900)}
  end

  # The rows of the cast the client is told landed.
  defp sent_rows(sent) do
    for {:server_spell_go, bin} <- sent,
        %{effects: effects} <- SpellPacketDecode.go(bin).targets,
        %{spell4_effect_id: id} <- effects,
        do: id
  end

  defp set_resource(zone, guid, amount) do
    Instance.change_vital(zone, guid, @resource, amount - resource(zone, guid))
    assert resource(zone, guid) == amount
  end

  defp resource(zone, guid), do: zone |> info(guid) |> Vital.value(@resource) |> trunc()
  defp info(zone, guid), do: zone_state(zone).player_info[guid]

  defp put_properties(zone, guid, properties),
    do: update_info(zone, guid, &%{&1 | properties: Map.merge(&1.properties, properties)})

  defp update_info({world_id, instance}, guid, fun) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[guid], fun)
    end)
  end
end
