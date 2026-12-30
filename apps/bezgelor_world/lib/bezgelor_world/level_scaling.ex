defmodule BezgelorWorld.LevelScaling do
  @moduledoc """
  A player's effective level: the level it is scaled down to (rally in a
  lower-level instance, mentoring a lower-level group member).

  The zone keeps it in the player's info as `:effective_level` (absent: not
  scaled). It lasts as long as that info: leaving the zone, a relog or a world
  change ends it. While it is set:

    * the base properties are those of the effective level
      (`BezgelorWorld.Spell.PlayerProperties.for_character/3`);
    * equipped items count at most at the effective level as their power
      level (`BezgelorWorld.ItemProperties.sum/2`; retail clamped rallied gear
      to the bracket's maximum level, patch notes of 2015-09-29);
    * the player's unit carries it as `:combat_level`, which the damage,
      rating and CC formulas read instead of `:level`
      (`BezgelorWorld.Spell.DamageCalculator`, `BezgelorWorld.Spell.CcResilience`);
    * the client is told in Stat 11 (MentorLevel in NexusForever). Checked in
      the client: 10 on a level 50 player gives `GetBasicStats().nEffectiveLevel`
      10, `GetLevel()` 10 and `IsMentoring()` true; 0 clears it.

  Boost: in a world whose flags have bit 8 (the SuperMall, Shade's Eve; `boost_level/2`) a
  living player below 50 plays at level 50 for as long as it is in the world (`:boost` in its
  info, set on entry and by the wake, cleared by death). Its base properties are those of level 50
  and its items' power levels are scaled up by 50 / real level. A boost is not a scaling down: a
  rallied run never boosts. Stat 11 says 50 while it lasts.

  Rally: a normal-difficulty instance created with the rally option (the
  portal dialog's "Rally to Group Level", and every normal dungeon and
  adventure the Group Finder makes, as retail is remembered to have done; no
  patch note says so) scales each player above
  its level down to it on entry (`rally_level/2`). A normal expedition is always
  rallied, however it is entered (`expedition_rally?/3`): its portal has no dialog to choose it in.

  Mentoring: a group member mentoring a lower-level one (`GroupLib.AcceptMentoring`,
  BezgelorWorld.Group.Core.mentor/4) plays at the mentee's level until either ends it,
  leaves the group or logs out (`BezgelorWorld.Zone.Instance.set_mentor_level/3`; in a
  rallied run the lower of the two).

  The real level stays for everything else: experience, quests, rewards,
  ability and AMP unlocks, portal level checks.

  Open questions:

    * Kill experience uses the real level (`BezgelorWorld.KillExperience`), so a
      player rallied well below its level earns no XP for foes its client
      shows at its effective level. How
      retail awarded XP while rallied is not documented in the patch notes; to
      be confirmed.
    * A mentee who levels up while mentored doesn't raise its mentor's level, and
      the client's "too far apart" countdown (ServerGroupMentorLeftAOI, 0x43A) isn't
      sent: mentoring lasts across distance and zones.
    * Out of range of the mentee the client still offers Mentor in the group
      menu, but sends nothing (`GroupLib.AcceptMentoring` needs the mentee's unit),
      so nothing happens and no error is shown. A message telling the player to
      move closer would help; it would have to come from the client side.
    * The equipped items' EffectiveItemLevel the client averages for
      `Unit:GetEffectiveItemLevel` (character sheet, Group Finder) still shows
      the unscaled item levels; the server would have to send the equipped
      items again.
  """

  @boost_level 50
  @boost_flag 8

  @doc """
  The level a player plays at: 50 while it is boosted (below the cap in a world whose flags have
  bit 8, see `boost_level/2`), else its effective level when scaled, otherwise its real level.
  `info` is the zone's player info (`:character`, `:boost`, `:effective_level`).
  """
  @spec level(map()) :: pos_integer()
  def level(info) do
    real = real_level(info)

    cond do
      Map.get(info, :boost) == true and real < @boost_level ->
        @boost_level

      is_integer(Map.get(info, :effective_level)) and Map.get(info, :effective_level) >= 1 and
          Map.get(info, :effective_level) < real ->
        Map.get(info, :effective_level)

      true ->
        real
    end
  end

  @doc "The effective level when the player is scaled or boosted, otherwise nil."
  @spec effective_level(map()) :: pos_integer() | nil
  def effective_level(info) do
    level = level(info)
    if level != real_level(info), do: level
  end

  @doc """
  The level a player below the cap is boosted to in a world whose flags have bit 8 (the
  SuperMall, 3094; Shade's Eve, 3044), else nil. DERIVED (our inference, see
  docs/design/designed-values.md): World.json has flag 8 on those two worlds only, and the
  2015 Shade's Eve guide says the instance is level 50 with anyone below the cap boosted up.
  """
  @spec boost_level(non_neg_integer(), pos_integer()) :: pos_integer() | nil
  def boost_level(world_id, real) when is_integer(real) do
    flags =
      case BezgelorData.Store.get_world(world_id) do
        {:ok, %{flags: flags}} when is_integer(flags) -> flags
        _ -> 0
      end

    if Bitwise.band(flags, @boost_flag) != 0 and real < @boost_level, do: @boost_level
  end

  # The cap on a boosted player's maximum health (property 7) and assault / support ratings
  # (35, 36). One real level 50 reference kit per class: `Kit.gear(class, 50, :quest)` through
  # `PlayerProperties.for_character/3` at 50. Health for Warrior (31675) was measured in the matrix's
  # real-50 runs; the other values are from the same pure stat computation (stats test, LV_RUN=1).
  # Our guess of the kit (the quest-tier gear of the encounter simulator), not a retail number.
  @boost_reference %{
    1 => %{7 => 31675.0, 35 => 7830.309375, 36 => 7830.309375},
    2 => %{7 => 31675.0, 35 => 4009.879575, 36 => 5162.477175},
    3 => %{7 => 27820.0, 35 => 7687.1925, 36 => 7687.1925},
    4 => %{7 => 27850.0, 35 => 3867.87645, 36 => 5020.47405},
    5 => %{7 => 27850.0, 35 => 3867.87645, 36 => 5020.47405},
    7 => %{7 => 27820.0, 35 => 7687.1925, 36 => 7687.1925}
  }

  @doc """
  The reference cap for a property of a boosted player of a class (see `@boost_reference`), or nil
  when the class or property has none.
  """
  @spec boost_cap(non_neg_integer() | nil, non_neg_integer()) :: float() | nil
  def boost_cap(class, property), do: get_in(@boost_reference, [class, property])

  @doc """
  The effective level to keep for a request: nil (not scaled) for 0 or a
  level at or above the real one, which scaling can't raise.
  """
  @spec normalize(integer(), pos_integer()) :: pos_integer() | nil
  def normalize(level, real) when is_integer(level) and level >= 1 and level < real, do: level
  def normalize(_level, _real), do: nil

  @doc """
  The level a rallied instance scales its players to: the instance's level
  (`BezgelorWorld.Instances.Rules.scaling_level/1`, the ScalingLevel its portal
  dialog shows, or the level the run was made at, `instance.level`: an expedition of a
  housing plot) for a normal run created with `rally`, otherwise nil. `instance`
  is the zone's instance data (`%{difficulty, rally, level}`), nil in the open world.
  """
  @spec rally_level(map() | nil, non_neg_integer()) :: pos_integer() | nil
  def rally_level(%{rally: true} = instance, world_id) do
    with 0 <- Map.get(instance, :difficulty, 0),
         level when is_integer(level) and level >= 1 <-
           Map.get(instance, :level) || BezgelorWorld.Instances.Rules.scaling_level(world_id) do
      level
    else
      _ -> nil
    end
  end

  def rally_level(_instance, _world_id), do: nil

  @doc "Whether the Group Finder rallies a run: normal dungeons and adventures (retail)."
  @spec group_finder_rally?(atom(), non_neg_integer()) :: boolean()
  def group_finder_rally?(kind, difficulty), do: difficulty == 0 and kind in [:dungeon, :adventure]

  @doc """
  Whether a run is rallied without anyone choosing it: every normal expedition with a level of its
  own, from its portal, the Group Finder or a GM (the patch notes of 2014-07-01 give
  shiphands the rallying system).
  """
  @spec expedition_rally?(atom(), non_neg_integer(), non_neg_integer()) :: boolean()
  def expedition_rally?(:expedition, 0, world_id),
    do:
      BezgelorWorld.Instances.Rules.scaling_level(world_id) > 0 or
        BezgelorWorld.Instances.Rules.party_levels(world_id) != nil

  def expedition_rally?(_kind, _difficulty, _world_id), do: false

  defp real_level(info), do: max(info |> Map.get(:character, %{}) |> Map.get(:level) || 1, 1)
end
