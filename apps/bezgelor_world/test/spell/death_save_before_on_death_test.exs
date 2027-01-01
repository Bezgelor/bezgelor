defmodule BezgelorWorld.Spell.DeathSaveBeforeOnDeathTest do
  @moduledoc """
  A player who holds an on-death effect and a death save (both DelayDeath, Spell4Effects type 121; the effect is of mode 2)
  is saved by a killing blow, whichever was put on first, and the effect waits for the death that does come. The one put
  on first went off: an AMP's effect is on from the login, so its player died with the healer's save, or their own, unused.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @delay_death_entry 10

  # {name, spell with the DelayDeath, class, the spell it casts}
  @on_death [
    {"Final Salvo", 56_710, 7, 61_169},
    {"Cheat Death", 57_227, 3, 57_234},
    {"From the Grave", 57_806, 3, 57_807},
    {"the rune Greater Good", 82_100, 1, 82_101}
  ]

  # {name, spell with the DelayDeath, its caster's class (nil: the player's own), its marker}
  @saves [
    {"Mending Probes", 60_177, 4, 77_637},
    {"Astral Infusion", 49_737, 7, 77_637},
    {"Homeward Bound", 61_172, nil, 61_173}
  ]

  setup do
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})

  defp holds?(zone, guid, spell4_id),
    do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell4_id))

  defp kill(zone, guid), do: Instance.death_admin(zone, guid, :kill)

  defp put_on(zone, caster, spell4_id, target) do
    cast(zone, caster, {:spell4, spell4_id}, target)
    eventually(fn -> holds?(zone, target, spell4_id) end)
  end

  # What a player beside them is sent: the spells started, and the DelayDeath entries' spells.
  defp told(packets) do
    %{
      started:
        for({:server_spell_start, bin} <- packets, do: SpellPacketDecode.start(bin).spell4_id),
      logged:
        for {:server_combat_log, <<_::2, @delay_death_entry::6, _::binary>> = bin} <- packets do
          {:ok, _type, r} = PacketReader.read_bits(PacketReader.new(bin), 6)
          {:ok, _holder, r} = PacketReader.read_uint32(r)
          {:ok, _target, r} = PacketReader.read_uint32(r)
          {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
          spell4_id
        end
    }
  end

  for {{effect, effect_id, class, effect_spell}, i} <- Enum.with_index(@on_death),
      {{save, save_id, healer_class, marker}, j} <- Enum.with_index(@saves),
      {order, k} <- Enum.with_index([:effect_first, :save_first]) do
    test "#{save} saves a player with #{effect} (#{order}), which goes off at the next death", %{
      zone: zone
    } do
      id = 7_870_000 + unquote(i) * 100 + unquote(j) * 10 + unquote(k) * 5
      at = {1000.0, 10.0, 1000.0}

      healer =
        enter_player(zone, id,
          class: unquote(healer_class || 4),
          level: 50,
          health: 10_000,
          position: at
        )

      player =
        enter_player(zone, id + 1,
          class: unquote(class),
          level: 50,
          health: 10_000,
          position: ahead(at, 0.0, 5.0)
        )

      saver = if unquote(healer_class), do: healer, else: player

      steps = [
        fn -> put_on(zone, player, unquote(effect_id), player) end,
        fn -> put_on(zone, saver, unquote(save_id), player) end
      ]

      for step <- if(unquote(order) == :effect_first, do: steps, else: Enum.reverse(steps)),
          do: step.()

      flush_sent()

      kill(zone, player)
      first = told(collect(600, id))
      assert first.logged == [unquote(save_id)], "what went off: #{inspect(first.logged)}"

      refute unquote(effect_spell) in first.started,
             "the on-death spell went off at a death that was prevented"

      assert player(zone, player).health > 0
      assert eventually(fn -> holds?(zone, player, unquote(marker)) end)

      assert holds?(zone, player, unquote(effect_id)),
             "the on-death effect was used up by the save"

      # After the hold (2 s at most) the save is spent: this blow kills, and the effect goes off.
      Process.sleep(2_000)
      flush_sent()
      kill(zone, player)
      second = told(collect(600, id))

      assert second.logged == [unquote(effect_id)],
             "what went off at the death: #{inspect(second.logged)}"

      assert unquote(effect_spell) in second.started,
             "the on-death spell did not go off at the death"

      # (Cheat Death holds the death for its 6 s)
      if unquote(effect_id) == 57_227,
        do: assert(Map.has_key?(zone_state(zone).player_info[player], :pending_death)),
        else: assert(player(zone, player).health == 0)
    end
  end
end
