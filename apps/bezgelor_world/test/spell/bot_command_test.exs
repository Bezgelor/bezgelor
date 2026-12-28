defmodule BezgelorWorld.Spell.BotCommandTest do
  @moduledoc """
  GitHub #2765: with an Engineer bot out, its summon button becomes the bot's ability
  (Spell4.spell4IdPetSwitch), but that spell ("Barrage - Base", "Blitz - Base", "Strobe - Base")
  has only a Fluff row: the bot never attacked. The spell that commands the bot, the same tier
  of "Player Cast - Barrage" / "Player Cast - Blitz" / "Strobe - Targeting", is now cast with it
  (`Spell.DesignedLinks`), and its PetCastSpell has the bot cast its attack.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.DesignedLinks

  @summon_cooldown_ms 1_100

  defp pets({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    state.player_info[guid] |> Map.get(:pets, %{}) |> Map.keys()
  end

  defp press(zone, guid, base, n),
    do:
      Instance.cast_spell(zone, guid, %{spell4_base_id: base, target_id: guid, client_cast_id: n})

  # ServerSpellStart: cast id (32), Spell4 (18), root (18), parent (18), then the caster's unit id.
  defp caster_of(data) do
    r = PacketReader.new(data)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    {:ok, _spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    caster
  end

  test "each tier of a bot's ability casts the same tier of its command" do
    on_finish = fn base, tier ->
      DesignedLinks.on_finish(%{base_spell_id: base, tier_index: tier})
    end

    assert on_finish.(34_051, 1) == [35_123]
    assert on_finish.(34_051, 4) == [56_277]
    assert on_finish.(34_410, 1) == []
    assert on_finish.(21_192, 1) == [52_419]
    assert on_finish.(21_192, 4) == [56_344]
    assert on_finish.(47_569, 1) == [82_988]
  end

  for {name, summon_base, attack} <- [
        # Artillerybot: Barrage -> target finder 49502; Bruiserbot: Blitz -> 51319;
        # Diminisherbot: Strobe -> 70594.
        {"Artillerybot", 27_002, 49_502},
        {"Bruiserbot", 27_082, 51_319},
        {"Diminisherbot", 27_021, 70_594}
      ] do
    test "the #{name}'s ability has the bot attack" do
      zone = start_zone()

      guid =
        enter(zone, connection(), position: {0.0, 0.0, 0.0}, character: [class: 2, level: 10])

      press(zone, guid, unquote(summon_base), 1)
      assert eventually(fn -> pets(zone, guid) != [] end, 3_000)
      [bot] = pets(zone, guid)

      Process.sleep(@summon_cooldown_ms)
      press(zone, guid, unquote(summon_base), 2)
      data = await_spell_start(unquote(attack), 3_000)
      assert caster_of(data) == bot
    end
  end
end
