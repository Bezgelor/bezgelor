defmodule BezgelorMod.Rulesets.Rewards do
  @moduledoc """
  What a ruleset gives, and giving it once.

  A reward list is a setting: `10=item:29208;50=title:78,item:77729x2`. What stands before the sign is the level at which
  it is earned, or for Lunatic the milestone. A part that cannot be read is left out.

  A reward is written down as earned, with what it gives, before anything is given. Items go by system mail with the key
  `ruleset:level`, which core pays once for all time; a title the character has is not given again. So a fault between
  the two leaves the reward pending, and `settle/2` tries again at the next login or level.
  """

  alias Bezgelor.Module.Api
  alias BezgelorMod.Rulesets
  alias BezgelorMod.Rulesets.{Run, Ruleset, Runs, Store, Texts}

  require Logger

  # What stands before the level in the key of a reward for a combination.
  @combined "with:"

  # A mail has room for ten.
  @attachments 10

  @type gift :: {:title, pos_integer()} | {:item, pos_integer(), pos_integer()}

  @doc "A reward list as `[{key, [gift]}]`, in the order written."
  @spec parse(String.t() | nil) :: [{String.t(), [gift()]}]
  def parse(nil), do: []

  def parse(text) do
    for entry <- String.split(text, ";", trim: true),
        [key, gives] <- [String.split(entry, "=", parts: 2)],
        key = String.trim(key),
        key != "",
        gifts = gifts(gives),
        gifts != [],
        do: {key, gifts}
  end

  @doc "The gifts of one reward: `title:78,item:77729x2`."
  @spec gifts(String.t()) :: [gift()]
  def gifts(text) do
    for part <- String.split(text, ",", trim: true),
        gift = gift(String.trim(part)),
        do: gift
  end

  defp gift("title:" <> id) do
    case Integer.parse(id) do
      {id, ""} when id > 0 -> {:title, id}
      _ -> nil
    end
  end

  defp gift("item:" <> rest) do
    case Integer.parse(rest) do
      {id, ""} when id > 0 -> {:item, id, 1}
      {id, "x" <> count} when id > 0 -> counted(id, Integer.parse(count))
      _ -> nil
    end
  end

  defp gift(_part), do: nil

  defp counted(id, {count, ""}) when count > 0, do: {:item, id, count}
  defp counted(_id, _count), do: nil

  @doc "The gifts as they are stored with an earned reward; `gifts/1` reads them again."
  @spec encode([gift()]) :: String.t()
  def encode(gifts) do
    Enum.map_join(gifts, ",", fn
      {:title, id} -> "title:#{id}"
      {:item, id, 1} -> "item:#{id}"
      {:item, id, count} -> "item:#{id}x#{count}"
    end)
  end

  @doc "The reward list of a ruleset in the settings now."
  @spec list(Ruleset.t()) :: [{String.t(), [gift()]}]
  def list(%Ruleset{rewards: nil}), do: []

  def list(%Ruleset{id: id}),
    do: parse(Map.get(Rulesets.settings_now(), Ruleset.rewards_key(id)))

  @doc "The rewards of a ruleset for having the others in `with` as well, in the settings now."
  @spec combined(Ruleset.t()) :: [{String.t(), [gift()]}]
  def combined(%Ruleset{with: []}), do: []

  def combined(%Ruleset{id: id}),
    do: parse(Map.get(Rulesets.settings_now(), Ruleset.combined_key(id)))

  @doc "The rewards of a list for the levels above `from`, where the run began, up to `level`."
  @spec due([{String.t(), [gift()]}], integer(), integer()) :: [{String.t(), [gift()]}]
  def due(list, from, level) do
    Enum.filter(list, fn {key, _gifts} ->
      match?({at, ""} when at > from and at <= level, Integer.parse(key))
    end)
  end

  @doc """
  Bring a character's runs up to its level: note the rewards it has earned, finish the runs that end at this level, and
  give what has not been given.
  """
  @spec settle(integer(), pos_integer() | nil) :: :ok
  def settle(character_id, level) do
    runs = Runs.of(character_id)

    for %Run{state: "active"} = run <- runs, is_integer(level) do
      if id = Ruleset.from_string(run.ruleset), do: reached(run, Ruleset.get(id), level, runs)
    end

    pay(character_id, runs)
  end

  defp reached(run, ruleset, level, runs) do
    for {key, gifts} <- ruleset |> list() |> due(run.joined_level, level),
        do: Runs.earn(run.id, key, encode(gifts))

    if Enum.all?(ruleset.with, &kept?(&1, runs)) do
      for {key, gifts} <- ruleset |> combined() |> due(run.joined_level, level),
          do: Runs.earn(run.id, @combined <> key, encode(gifts))
    end

    if is_integer(ruleset.finish_level) and level >= ruleset.finish_level do
      with :ok <- Store.finish(run.character_id, ruleset.id, ruleset.finish_level),
           do: tell(run.character_id, Texts.finished(ruleset))
    end
  end

  # Does the character keep to this ruleset, or has it done so to its end?
  defp kept?(id, runs),
    do:
      Enum.any?(runs, &(&1.ruleset == Atom.to_string(id) and &1.state in ["active", "finished"]))

  @doc "A milestone of an active run is reached: note its reward and give it."
  @spec milestone(Run.t(), String.t()) :: :ok
  def milestone(%Run{} = run, key) do
    with id when id != nil <- Ruleset.from_string(run.ruleset),
         {_key, gifts} <- id |> Ruleset.get() |> list() |> List.keyfind(key, 0) do
      Runs.earn(run.id, key, encode(gifts))
      pay(run.character_id, [run])
    end

    :ok
  end

  # Runs that have ended keep what they earned, so theirs is paid too.
  defp pay(character_id, runs) do
    by_id = Map.new(runs, &{&1.id, &1})

    for reward <- Runs.pending(Map.keys(by_id)),
        ruleset = by_id[reward.run_id].ruleset |> Ruleset.from_string() do
      case give(character_id, Ruleset.get(ruleset), reward) do
        :ok ->
          Runs.granted(reward.run_id, reward.key)

        {:error, reason} ->
          Logger.warning(
            "rulesets: reward #{ruleset}:#{reward.key} of character #{character_id} waits: #{inspect(reason)}"
          )
      end
    end

    :ok
  end

  defp give(character_id, ruleset, reward) do
    gifts = gifts(reward.gives)
    titles = for {:title, id} <- gifts, do: id
    items = Enum.take(for({:item, id, count} <- gifts, do: {id, count}), @attachments)

    with :ok <- titles(character_id, titles),
         :ok <- mail(character_id, ruleset, reward.key, items) do
      tell(character_id, given(ruleset, reward.key, gifts, items))
      :ok
    end
  end

  defp titles(character_id, ids) do
    Enum.reduce_while(ids, :ok, fn id, :ok ->
      case Api.grant_title(Rulesets.ctx(), character_id, id) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp mail(_character_id, _ruleset, _key, []), do: :ok

  defp mail(character_id, ruleset, key, items) do
    reward = %{
      key: "#{ruleset.id}:#{key}",
      sender: "Rulesets",
      subject: "#{ruleset.name}: #{earned_by(key)}",
      message: "A reward for keeping to the rules of #{ruleset.name}.",
      items: items
    }

    with {:ok, _} <- Api.mail_reward(Rulesets.ctx(), character_id, reward), do: :ok
  end

  defp given(ruleset, key, gifts, items) do
    "#{ruleset.name}, #{earned_by(key)}: #{describe(gifts)}." <>
      if(items == [], do: "", else: " Items are in your mailbox.")
  end

  @doc "What earns a reward, in words."
  @spec earned_by(String.t()) :: String.t()
  def earned_by("quests"), do: "quests completed"
  def earned_by("zones"), do: "zones explored"
  def earned_by("reputation"), do: "highest reputation"
  def earned_by(@combined <> level), do: "level #{level}, combined"
  def earned_by(key), do: "level #{key}"

  @doc "The gifts in words: `the title The Dauntless, Road Render (Red)`."
  @spec describe([gift()]) :: String.t()
  def describe(gifts) do
    Enum.map_join(gifts, ", ", fn
      {:title, id} -> "the title #{Texts.title(id)}"
      {:item, id, 1} -> Texts.item(id)
      {:item, id, count} -> "#{count} x #{Texts.item(id)}"
    end)
  end

  defp tell(character_id, text), do: Api.tell(Rulesets.ctx(), character_id, text)
end
