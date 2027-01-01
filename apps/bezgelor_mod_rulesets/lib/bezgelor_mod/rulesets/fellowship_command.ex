defmodule BezgelorMod.Rulesets.FellowshipCommand do
  @moduledoc """
  `/c fellowship`, for characters of Together Forever:

  | Typed | What it does |
  |---|---|
  | `/c fellowship` | the members |
  | `/c fellowship invite NAME` | ask somebody; the invitation names the rulesets that come with it |
  | `/c fellowship accept` | take these rulesets on and join |
  | `/c fellowship remove NAME` | the founder takes out a member who has been away for long, and anybody such a founder |
  | `/c fellowship leave confirm` | leave, and Together Forever with it |
  """

  alias Bezgelor.Module.{Api, Caller}
  alias BezgelorDb.Characters
  alias BezgelorMod.Rulesets
  alias BezgelorMod.Rulesets.{Command, Fellowships, Rules, Ruleset, Runs, Store}

  @together :together_forever
  # The rulesets a fellowship shares: the ones about experience, so that its members keep pace.
  @shared [:slow_and_steady, :exhaustion, :trial_of_heroism, :boaring_adventure]

  @doc "The lines answered to `/c fellowship args`."
  @spec run([String.t()], Caller.t()) :: [String.t()]
  def run(args, %Caller{} = caller) do
    case args do
      [] -> show(caller)
      [verb | rest] -> act(String.downcase(verb), rest, caller)
    end
  end

  defp act("invite", [_ | _] = name, caller), do: answer(invite(Enum.join(name, " "), caller))
  defp act("accept", [], caller), do: accept(caller)
  defp act("remove", [_ | _] = name, caller), do: answer(remove(Enum.join(name, " "), caller))

  defp act("leave", rest, caller),
    do: Command.run(["together", "leave" | rest], caller)

  defp act(_verb, _rest, _caller) do
    [
      "/c fellowship shows your fellowship. Also: invite NAME, accept, remove NAME, leave confirm."
    ]
  end

  defp answer({:error, why}), do: [why]
  defp answer(lines) when is_list(lines), do: lines

  # -- The members -----------------------------------------------------------------------------------------

  defp show(caller) do
    case Fellowships.of(caller.character_id) do
      nil ->
        if together?(caller.character_id),
          do: [
            "You have no fellowship yet, and no kill gives experience until you have. /c fellowship invite NAME"
          ],
          else: [
            "A fellowship is for characters with the ruleset Together Forever. /c ruleset together says more."
          ]

      fellowship ->
        ids = Enum.map(fellowship.members, & &1.character_id)
        names = Characters.names_by_id(ids)
        levels = Characters.levels(ids)

        ["Your fellowship:"] ++
          for id <- ids do
            founder = if id == fellowship.founder_id, do: ", founder", else: ""
            "#{names[id]}, level #{levels[id]}#{founder}"
          end
    end
  end

  defp together?(character_id), do: @together in Store.active(character_id)

  # -- Inviting --------------------------------------------------------------------------------------------

  defp invite(name, caller) do
    with :ok <- may_invite(caller),
         {:ok, target} <- find(name),
         :ok <- may_be_asked(target, caller),
         shared = shared(caller.character_id),
         :ok <- may_share(target.id, shared),
         :ok <- ask(target, shared, caller) do
      Api.tell(Rulesets.ctx(), target.id, invitation(caller.name, shared))

      [
        "#{target.name} is asked to join your fellowship, and has #{Store.invite_minutes()} minutes to answer."
      ]
    end
  end

  defp may_invite(caller) do
    cond do
      not together?(caller.character_id) ->
        {:error, "To have a fellowship, take on Together Forever: /c ruleset together"}

      too_high?(caller.level) ->
        {:error, "A fellowship is formed up to level #{join_level()}."}

      full?(caller.character_id) ->
        {:error, full()}

      true ->
        :ok
    end
  end

  defp may_be_asked(target, caller) do
    me = Characters.get_character(caller.character_id)
    run = Runs.get(target.id, @together)

    cond do
      target.id == caller.character_id ->
        {:error, "You are in your own fellowship already."}

      target.faction_id != me.faction_id ->
        {:error, "A fellowship is of one faction."}

      Fellowships.of(target.id) != nil ->
        {:error, "#{target.name} is in a fellowship already."}

      run != nil and run.state != "active" ->
        {:error, "#{target.name} has had Together Forever already, and it can be had once."}

      too_high?(target.level) ->
        {:error, "#{target.name} is above level #{join_level()}, where a fellowship is formed."}

      true ->
        :ok
    end
  end

  # The rulesets of the one who asks that the other has to take on too.
  defp shared(character_id), do: Enum.filter(Store.active(character_id), &(&1 in @shared))

  defp may_share(target_id, shared) do
    active = Store.active(target_id)
    wanted = [@together | shared] -- active

    cond do
      id = Enum.find(wanted, &(Runs.get(target_id, &1) != nil)) ->
        {:error,
         "That character has had #{Ruleset.get(id).name} already, which your fellowship keeps to."}

      id = Enum.find(wanted, &Rules.conflict(&1, active)) ->
        {:error,
         "That character has a ruleset that cannot be combined with #{Ruleset.get(id).name}."}

      true ->
        :ok
    end
  end

  defp ask(target, shared, caller) do
    case Store.invite(caller.character_id, target.id, shared) do
      :ok -> :ok
      {:error, :asked} -> {:error, "#{target.name} has an invitation to answer first."}
      {:error, _} -> {:error, Command.sorry()}
    end
  end

  defp invitation(name, shared) do
    "#{name} asks you to join a fellowship for life, under the rules of #{Ruleset.names([@together | shared])}. " <>
      "/c ruleset NAME shows the rules. /c fellowship accept takes them on."
  end

  # -- Accepting -------------------------------------------------------------------------------------------

  defp accept(caller) do
    case Store.invitation(caller.character_id) do
      nil -> ["Nobody has asked you to join a fellowship, or the time to answer is over."]
      invitation -> accept(invitation, caller)
    end
  end

  # The one who accepts takes the rulesets on, so the same is asked of them as of anybody who does.
  defp accept(%{shared: shared}, caller) do
    wanted = [@together | shared] -- Store.active(caller.character_id)
    why = Enum.find_value(wanted, &Command.refusal(Ruleset.get(&1), caller))

    if why do
      [why]
    else
      data = Map.new(wanted, &{&1, Command.data(&1, caller)})

      case Store.accept(caller.character_id, caller.level, data) do
        {:ok, mates} ->
          for id <- mates,
              do: Api.tell(Rulesets.ctx(), id, "#{caller.name} has joined your fellowship.")

          [
            "You have joined the fellowship, under the rules of #{Ruleset.names([@together | shared])}."
          ]

        {:error, :full} ->
          [full()]

        {:error, :gone} ->
          ["Who asked you has no fellowship any more."]

        {:error, :in_one} ->
          ["You are in a fellowship already."]

        {:error, _} ->
          [Command.sorry()]
      end
    end
  end

  # -- Removing --------------------------------------------------------------------------------------------

  # A member who stops playing would keep everybody from experience. So would a founder, whom any member can remove.
  defp remove(name, caller) do
    with {:ok, target} <- find(name),
         {:ok, fellowship, member} <- member(target.id, caller.character_id),
         :ok <- may_remove(target.id, fellowship.founder_id, caller.character_id),
         :ok <- away(target, member),
         :left <- Store.leave(target.id, @together, target.level) do
      ["#{target.name} is no longer in your fellowship."]
    else
      {:error, :not_active} -> {:error, "Who has completed Together Forever is not waited for."}
      {:error, :failed} -> {:error, Command.sorry()}
      {:error, _} = error -> error
    end
  end

  defp member(target_id, character_id) do
    with %{members: members} = fellowship <- Fellowships.of(character_id),
         %{} = member when target_id != character_id <-
           Enum.find(members, &(&1.character_id == target_id)) do
      {:ok, fellowship, member}
    else
      _ -> {:error, "Your fellowship has no other member of that name."}
    end
  end

  defp may_remove(target_id, founder_id, character_id) do
    if founder_id in [target_id, character_id],
      do: :ok,
      else: {:error, "Only the founder can remove another member."}
  end

  defp away(target, member) do
    days = Rulesets.settings_now().fellowship_absent_days

    if DateTime.diff(DateTime.utc_now(), target.last_online || member.joined_at, :day) >= days,
      do: :ok,
      else: {:error, "#{target.name} can be removed after #{days} days away."}
  end

  # -- Common ----------------------------------------------------------------------------------------------

  defp find(name) do
    case Characters.get_character_by_name(name) do
      nil -> {:error, "There is no character of that name."}
      character -> {:ok, character}
    end
  end

  defp full?(character_id) do
    case Fellowships.of(character_id) do
      nil -> false
      fellowship -> length(fellowship.members) >= Rulesets.settings_now().fellowship_size
    end
  end

  defp full, do: "A fellowship has room for #{Rulesets.settings_now().fellowship_size}."

  defp join_level, do: Rulesets.settings_now().join_level
  defp too_high?(level), do: not is_integer(level) or level > join_level()
end
