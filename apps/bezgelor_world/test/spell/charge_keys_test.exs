defmodule BezgelorWorld.Spell.ChargeKeysTest do
  @moduledoc """
  The keys of the ChargeRelease abilities (Charged Shot, Vitality Burst, Sustain, Soothe) under each
  setting of the client's two casting options: what the packets the client sends for a press, a release
  and a second tap do.

    * both off (`charge_key: :toggle`): a ClientCastSpell per tap;
    * "press and hold" on (`:hold`): a ClientCastSpell as the key goes down and one as it comes up;
    * "continuously cast" on (no `charge_key`): ClientCastSpellContinuous, whose release is `Caster.release/4`.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @charged_shot 20_684
  @root 34_718
  @c1 34_720
  @c2 34_722
  @c3 36_691
  # Vitality Burst (Spellslinger): no cooldown of its own.
  @vitality_burst 23_479
  @vitality_root 39_132
  @quick_draw 27_638
  # Rapid Fire (Spellslinger, a RapidTap spell).
  @rapid_fire 21_056

  defp unit do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {1.5, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(7, 10),
      alive?: true,
      class: 7,
      vitals: %{9 => 100.0, 15 => 100.0},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # A ClientCastSpell with client cast id `id`.
  defp packet(c, key, id, now, base \\ @charged_shot) do
    request = %{spell4_base_id: base, client_cast_id: id, confirm_cast: true, charge_key: key}
    Caster.cast(c, request, unit(), now)
  end

  # A ClientCastSpellContinuous press.
  defp continuous(c, now, base \\ @charged_shot),
    do: Caster.cast(c, %{spell4_base_id: base, client_cast_id: 0}, unit(), now)

  defp stages(c, root \\ @root),
    do: for(%{root_spell4_id: ^root} = p <- Map.values(c.pending), do: p.spell4.id)

  defp ops(actions), do: for({_, op, data} <- actions, is_binary(data), do: op)

  # {client cast id, spell, result} of each ServerSpellCastResult.
  defp results(actions) do
    for {_, :server_spell_cast_result, <<id::little-32, _::binary>> = data} <- actions do
      {:ok, ^id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, _spell4, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {id, result}
    end
  end

  defp confirmed(actions),
    do: for({_, :server_spell_confirm_cast, <<id::little-32, _::binary>>} <- actions, do: id)

  # {spell, process_cooldown} of each ServerSpellThresholdClear.
  defp clears(actions) do
    for {_, :server_spell_threshold_clear, data} <- actions do
      {:ok, spell4, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, bit, _} = PacketReader.read_bits(r, 1)
      {spell4, bit == 1}
    end
  end

  # Quick Draw puts the global cooldown on; the time it ends.
  defp on_global_cooldown do
    {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @quick_draw}, unit(), 0)
    until = Caster.global_cooldown_until(c)
    assert until > 300
    {c, until}
  end

  defp check(actions) do
    if ClientOracle.available?() do
      for {_, op, data} <- actions, is_binary(data), do: assert({op, :ok} == {op, ClientOracle.accepts?(op, data)})
    end
  end

  # The charge's own timers up to `now`.
  defp charge_until(c, now),
    do: Enum.reduce(for(t <- [1_000, 2_400], t <= now, do: t), c, &elem(Caster.threshold_expired(&2, @root, unit(), &1), 0))

  for key <- [:toggle, :hold], {at, stage} <- [{400, @c1}, {1_500, @c2}, {4_000, @c3}] do
    test "the second ClientCastSpell (#{key}) after #{at} ms fires stage #{stage}, once, and confirms the client's cast" do
      {c, _} = packet(Caster.new(), unquote(key), 5, 0)
      assert %{kind: :charge} = c.thresholds[@root]
      c = charge_until(c, unquote(at))

      {c, actions} = packet(c, unquote(key), 6, unquote(at))
      check(actions)
      assert stages(c) == [unquote(stage)]
      assert c.thresholds == %{}
      assert confirmed(actions) == [6]
      assert clears(actions) == [{@root, true}]
      assert c.cooldowns[@root] == unquote(at) + 10_000
    end
  end

  # Soothe, Charged Shot, Vitality Burst, Sustain: at every tier.
  test "the four charge-ups are told from other abilities by their cast method" do
    for base <- [19_207, @charged_shot, @vitality_burst, 27_504], tier <- 1..9 do
      assert Caster.charge_ability?(%{spell4_base_id: base, tier: tier})
    end

    refute Caster.charge_ability?(%{spell4_base_id: @quick_draw})
    refute Caster.charge_ability?(%{spell4_base_id: @rapid_fire})
  end

  test "a full charge fires by itself at the end of its window" do
    {c, _} = packet(Caster.new(), :toggle, 5, 0)
    {c, _} = Caster.threshold_expired(charge_until(c, 8_200), @root, unit(), 8_200)
    assert stages(c) == [@c3]
  end

  describe "a press during the global cooldown" do
    test "continuous: released before it ends, it fires its first stage then and charges nothing" do
      {c, until} = on_global_cooldown()
      {c, _} = continuous(c, 100)
      assert {c, []} = Caster.release(c, @charged_shot, unit(), 160)

      {c, actions} = Caster.cast_queued(c, 0, unit(), until)
      check(actions)
      assert stages(c) == [@c1]
      assert c.thresholds == %{}
      assert c.queued == %{}
    end

    test "still held as it ends, it charges until the release" do
      {c, until} = on_global_cooldown()
      {c, _} = continuous(c, 100)
      {c, _} = Caster.cast_queued(c, 0, unit(), until)
      assert %{kind: :charge} = c.thresholds[@root]
      assert stages(c) == []
      {c, _} = Caster.release(c, @charged_shot, unit(), until + 200)
      assert stages(c) == [@c1]
    end

    test "a quick double tap with no cooldown in the way: both taps fire at once, none charges" do
      {c, _} = continuous(Caster.new(), 0, @vitality_burst)
      {c, _} = Caster.release(c, @vitality_burst, unit(), 60)
      assert [_first] = stages(c, @vitality_root)
      until = Caster.global_cooldown_until(c)
      {c, _} = continuous(c, 200, @vitality_burst)
      {c, _} = Caster.release(c, @vitality_burst, unit(), 260)
      {c, _} = Caster.cast_queued(c, 0, unit(), until)
      assert [_first, _second] = stages(c, @vitality_root)
      assert c.thresholds == %{}
    end

    # The client sends no release for a press nothing answered (0x1403be120): it is answered with a Clear.
    test "hold: the press is answered at once, its release waits with it, and it fires as the cooldown ends" do
      {c, until} = on_global_cooldown()
      {c, actions} = packet(c, :hold, 5, 100)
      check(actions)
      assert clears(actions) == [{@root, false}]
      assert {c, []} = packet(c, :hold, 6, 160)

      {c, actions} = Caster.cast_queued(c, 0, unit(), until)
      check(actions)
      assert stages(c) == [@c1]
      assert c.thresholds == %{}
      assert confirmed(actions) == [5]
      # The client's object for the release: dropped, without a message (CastResult 0).
      assert results(actions) == [{6, 0}]
    end

    test "hold: a tap and then a press that is held charges" do
      {c, until} = on_global_cooldown()
      {c, _} = packet(c, :hold, 5, 50)
      {c, _} = packet(c, :hold, 6, 110)
      {c, _} = packet(c, :hold, 7, 250)
      {c, _} = Caster.cast_queued(c, 0, unit(), until)
      assert %{kind: :charge} = c.thresholds[@root]
      assert stages(c) == []
    end

    test "toggle: a tap starts the charge as it ends, a further one meanwhile changes nothing" do
      {c, until} = on_global_cooldown()
      {c, actions} = packet(c, :toggle, 5, 100)
      assert clears(actions) == []
      {c, _} = packet(c, :toggle, 6, 300)
      {c, _} = Caster.cast_queued(c, 0, unit(), until)
      assert %{kind: :charge} = c.thresholds[@root]
      {c, _} = packet(c, :toggle, 7, until + 200)
      assert stages(c) == [@c1]
    end

    test "hold: the release of a press another ability replaced does not take that one's place" do
      {c, until} = on_global_cooldown()
      {c, _} = packet(c, :hold, 5, 100)
      {c, _} = Caster.cast(c, %{spell4_base_id: @rapid_fire, client_cast_id: 6}, unit(), 150)
      {c, actions} = packet(c, :hold, 7, 200)
      assert results(actions) == [{7, 0}]
      assert %{spell4_base_id: @rapid_fire} = c.queued[0]
      {c, _} = Caster.cast_queued(c, 0, unit(), until)
      refute Map.has_key?(c.thresholds, @root)
    end
  end

  # Earlier than the client's queue window (player.abilityQueueMax, 500 ms) nothing waits.
  describe "a client's press too early in the global cooldown to be queued" do
    defp sent(c, key, id, now) do
      request = %{spell4_base_id: @charged_shot, client_cast_id: id, confirm_cast: true, charge_key: key}
      Caster.cast(c, Map.put(request, :queue_window, true), unit(), now)
    end

    test "continuous: it is refused and its release does nothing" do
      {c, until} = on_global_cooldown()
      request = %{spell4_base_id: @charged_shot, client_cast_id: 0, queue_window: true}
      {c, actions} = Caster.cast(c, request, unit(), until - 501)
      check(actions)
      assert results(actions) == [{0, 0x0E}]
      assert c.queued == %{}
      assert {^c, []} = Caster.release(c, @charged_shot, unit(), until - 440)
    end

    test "hold: it is refused, its release casts nothing, and the next press charges" do
      {c, until} = on_global_cooldown()
      {c, actions} = sent(c, :hold, 5, until - 900)
      check(actions)
      # The Clear has the client send the release (0x1403be120).
      assert clears(actions) == [{@root, false}]
      assert results(actions) == [{5, 0x0E}]
      {c, actions} = sent(c, :hold, 6, until - 300)
      assert results(actions) == [{6, 0}]
      assert c.queued == %{}

      {c, _} = sent(c, :hold, 7, until - 200)
      {c, _} = Caster.cast_queued(c, 0, unit(), until)
      assert %{kind: :charge} = c.thresholds[@root]
    end

    test "hold: a queued tap refused as it wakes (the cooldown went on) leaves no release to wait for" do
      {c, until} = on_global_cooldown()
      {c, _} = sent(c, :hold, 5, until - 400)
      {c, _} = sent(c, :hold, 6, until - 340)
      c = %{c | global_cooldowns: %{0 => until + 900}}
      {c, actions} = Caster.cast_queued(c, 0, unit(), until)
      assert Enum.sort(results(actions)) == [{5, 0x0E}, {6, 0}]
      assert c.queued == %{}

      {c, _} = sent(c, :hold, 7, until + 900)
      assert %{kind: :charge} = c.thresholds[@root]
    end
  end

  describe "a cancelled charge" do
    for {how, stop} <- [
          {"stopped by the client", quote(do: &Caster.stop(&1, &2, &3, &4))},
          {"interrupted", quote(do: fn c, _id, unit, now -> Caster.interrupt(c, 0x101, unit, now) end)},
          {"countered by a dash", quote(do: fn c, _id, unit, now -> Caster.counter_own(c, 0x101, unit, now) end)}
        ],
        {at, stage} <- [{300, 1}, {1_200, 2}, {3_000, 3}] do
      test "#{how} at stage #{stage}: no cooldown, and nothing fires" do
        {c, _} = packet(Caster.new(), :hold, 5, 0)
        %{cast_id: id} = c.thresholds[@root]
        c = charge_until(c, unquote(at))

        {c, actions} = unquote(stop).(c, id, unit(), unquote(at))
        check(actions)
        assert clears(actions) == [{@root, false}]
        refute :server_spell_cooldown_start in ops(actions)
        assert c.cooldowns == %{}
        assert c.shared_cooldowns == %{}
        assert c.thresholds == %{}
        assert stages(c) == []
        assert {^c, []} = Caster.threshold_expired(c, @root, unit(), 8_200)
      end
    end

    test "a foe's interrupt starts the cooldown, and the key coming up afterwards casts nothing" do
      {c, _} = packet(Caster.new(), :hold, 5, 0)
      {c, actions} = Caster.interrupt_controlled(c, 0x101, unit(), 1_200, true)
      check(actions)
      assert clears(actions) == [{@root, true}]
      assert :server_spell_cooldown_start in ops(actions)
      assert c.cooldowns[@root] == 1_200 + 10_000
      assert c.thresholds == %{}

      {c, _} = packet(c, :hold, 6, 1_900)
      assert c.thresholds == %{}
      assert stages(c) == []

      # Crowd control that no other unit did (the player's own flight) costs nothing.
      {c, _} = packet(Caster.new(), :hold, 5, 0)
      {c, actions} = Caster.interrupt_controlled(c, 0x101, unit(), 1_200)
      assert clears(actions) == [{@root, false}]
      assert c.cooldowns == %{}
    end

    test "hold: the key coming up afterwards casts nothing, and the next press charges" do
      {c, _} = packet(Caster.new(), :hold, 5, 0)
      {c, _} = Caster.interrupt(c, 0x101, unit(), 1_200)
      {c, actions} = packet(c, :hold, 6, 1_900)
      assert c.thresholds == %{}
      assert stages(c) == []
      check(actions)
      assert ops(actions) == [:server_spell_cast_result, :server_spell_threshold_clear]
      assert results(actions) == [{6, 0}]
      # (Had it been a press, its key would send nothing more without a threshold packet.)
      assert clears(actions) == [{@root, false}]

      {c, _} = packet(c, :hold, 7, 2_300)
      assert %{kind: :charge} = c.thresholds[@root]
    end

    test "hold: a release that never came does not swallow a press made much later" do
      {c, _} = packet(Caster.new(), :hold, 5, 0)
      {c, _} = Caster.interrupt(c, 0x101, unit(), 1_200)
      {c, _} = packet(c, :hold, 6, 3_300)
      assert %{kind: :charge} = c.thresholds[@root]
    end

    test "toggle: no key is down, so the next tap charges at once" do
      {c, _} = packet(Caster.new(), :toggle, 5, 0)
      {c, _} = Caster.interrupt(c, 0x101, unit(), 1_200)
      {c, _} = packet(c, :toggle, 6, 1_400)
      assert %{kind: :charge} = c.thresholds[@root]
    end

    test "continuous: the release afterwards does nothing" do
      {c, _} = continuous(Caster.new(), 0)
      {c, _} = Caster.interrupt(c, 0x101, unit(), 1_200)
      assert {^c, []} = Caster.release(c, @charged_shot, unit(), 1_300)
    end
  end

  test "hold: a refused press is answered, so the key works again, and its release starts no charge" do
    {c, _} = packet(Caster.new(), :hold, 5, 0)
    {c, _} = packet(c, :hold, 6, 400)
    c = %{c | pending: %{}}
    ready = c.cooldowns[@root]
    late = ready - 100

    {c, actions} = packet(c, :hold, 7, late)
    check(actions)
    assert [{7, result}] = results(actions)
    assert result > 0
    assert clears(actions) == [{@root, false}]
    assert c.thresholds == %{}

    # Its key comes up when the cooldown is over: that is no press.
    {c, actions} = packet(c, :hold, 8, ready + 100)
    assert results(actions) == [{8, 0}]
    assert c.thresholds == %{}

    {c, _} = packet(c, :hold, 9, ready + 300)
    assert %{kind: :charge} = c.thresholds[@root]
  end

  test "toggle: a refused press gets its result alone" do
    {c, _} = packet(Caster.new(), :toggle, 5, 0)
    {c, _} = packet(c, :toggle, 6, 400)
    c = %{c | pending: %{}}
    {c, actions} = packet(c, :toggle, 7, 5_000)
    assert [{7, _}] = results(actions)
    assert clears(actions) == []
    {c, _} = packet(c, :toggle, 8, c.cooldowns[@root] + 10)
    assert %{kind: :charge} = c.thresholds[@root]
  end

  test "hold: the key of a charge that fired by itself comes up and starts no other" do
    {c, _} = packet(Caster.new(), :hold, 5, 0, @vitality_burst)
    expires = c.thresholds[@vitality_root].expires_at
    {c, _} = Caster.threshold_expired(c, @vitality_root, unit(), expires)
    assert [_stage] = stages(c, @vitality_root)
    {c, _} = packet(c, :hold, 6, expires + 500, @vitality_burst)
    assert c.thresholds == %{}
    assert [_stage] = stages(c, @vitality_root)
  end

  # Rapid Fire: two ClientCastSpells are two presses, whatever its key.
  test "another ability's second ClientCastSpell is a press, not a release" do
    {c, _} = on_global_cooldown()
    {c, _} = packet(c, :hold, 5, 100, @rapid_fire)
    {c, actions} = packet(c, :hold, 6, 200, @rapid_fire)
    assert %{client_cast_id: 6} = c.queued[0]
    assert clears(actions) == []
  end
end
