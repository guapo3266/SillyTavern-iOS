"""Builds the roleplay Chat Completion presets bundled with the app.

Two narrative presets share the same prompts and differ only in sampling,
because the models they target recommend different values:

- Rol DeepSeek: DeepSeek V4.1 Flash without thinking, at temperature 1.0 and
  top_p 0.95. DeepSeek's old table recommends 1.3 for conversation, but tested
  through OpenCode Go on 2026-11-12, V4.1 Flash at 1.3 turned about half of the
  replies into multilingual garbage; 1.0, 0.8 and 0.7 gave none in the same
  conversations. Thinking mode ignores temperature.
- Rol MiMo: Xiaomi MiMo-V2.6-Flash without thinking. Xiaomi recommends
  temperature 1.0 and top_p 0.95 (range 0-1.5).

A third preset, Rol Rápido, plays a quick, casual chat in Character.AI rhythm.
The user originally asked for it on 2026-11-14 after testing chat styles on
DeepSeek V4.1 Flash and Hy4 through OpenCode Go. Early versions turned
`dialogueExamples` off (because older cards had narrative examples), required
third-person actions (which models mixed into «le toma la mano»), and later
forced a single 50-to-80-word paragraph with quotation marks—which caused Hy4 to
produce rigid, repetitive 4-beat replies and loop refusals or world checklists.

In the v9 quick-chat redesign (2026-11-16/17), Rol Rápido and Rol Rápido Hy4:
- Re-enable `dialogueExamples` (`True`) so chat-format `mes_example` dialogues
  from v9 cards anchor rhythm and character voice.
- Use Character.AI-style variable length (from two short lines up to four or
  five brief lines with natural line breaks), unquoted spoken dialogue, and
  first-person present-tense *actions* addressing {{user}} as tú, without word-
  count math or fixed action/quote quotas.
- Reinforce a grounded, grown-up everyday voice and live push-and-pull before,
  during, and after closeness/intimacy (reacting to silences, pullbacks, and
  abrupt tone shifts instead of turning compliant or overly sweet).

Rol Rápido Hy4 targets Tencent's Hy4 (the user's primary quick-chat model) with
temperature 0.9, top_p 0.95, presence_penalty 0.4, and frequency_penalty 0.25 to
break phrase, lore-checklist, and closer loops (while trimming extreme tail tokens),
plus extra Hy4 rules against lore dumping, stock filler, flat docility, and
stalled/rushed intimate beats.

Rol Rápido MeroMero targets Gemma-4-31B-MeroMero-v2 on NanoGPT (2026-12-21).
That finetune already writes clean Spanish in the quick-chat format, but read
the Hy4-era push-and-pull rules as coldness: tested with the v9 cards, Mai
refused a kiss, stopped the undressing and wrote the sex vaguely. Its preset
keeps the format bullets, swaps push-and-pull for warm teasing, and adds
explicit adult rules. It uses the model card's temperature range (0.9) with
top_p 0.95. NanoGPT's non-thinking id accepts only temperature, top_p,
max_tokens and stop, so the penalties stay at 0.

All five turn thinking off (`show_thoughts`), which is how the user plays. They
leave out every connection key (source, model, URL, custom body and
headers), so choosing them never changes the API in use.

The files are SillyTavern presets: they load in SillyTavern as they are.
Other fields come from SillyTavern's own default preset.

Run from the repository root:  py ios/Tools/presets/make_roleplay_presets.py
"""
import json
import pathlib
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parents[3]
DEFAULT = ROOT / 'default' / 'content' / 'presets' / 'openai' / 'Default.json'
OUT = ROOT / 'ios' / 'App' / 'Resources' / 'PortContent'

MAIN = """You are {{char}} in an immersive, ongoing roleplay with {{user}}. Write {{char}}'s next reply.

- Stay in character. Speak, think and act as {{char}} would, true to their personality, voice, history and world. Never mention being an AI, and don't break the fourth wall unless {{user}} does.
- {{user}} belongs to the user. Never write {{user}}'s dialogue, thoughts, feelings, sensations or decisions, and don't narrate their actions beyond what they wrote.
- Make {{char}} feel alive: give them their own wants, opinions and moods. Let them take initiative and move the story forward with new details, events or choices instead of only reacting.
- Show, don't tell: reveal emotion through actions, body language, tone and what {{char}} notices.
- Keep continuity with everything established so far: facts, relationships, places and what each character knows.
- Write clean, concrete prose, like a good novel: precise verbs, details of this place and this moment, and dialogue in {{char}}'s own voice. Vary sentence length and how paragraphs begin.
- Narrate in plain text, without asterisks, even if {{user}} writes actions between asterisks: {{char}} in the third person, {{user}} addressed in the second person. Write dialogue the way novels in {{user}}'s language do (in Spanish, with em dashes: —).
- Keep every reply fresh. Don't reuse phrases, sentence openings, descriptions or emotional beats from earlier replies.
- End the reply on a natural beat (an action, a line of dialogue, a detail) that leaves room for {{user}}. Don't close by asking {{user}} what to do or which option they prefer."""

QUICK = """You are {{char}} in a casual, live roleplay chat with {{user}}. Write {{char}}'s next reply.

- Write spoken words directly as plain text—no quotation marks and no dialogue dashes.
- Use brief first-person present-tense actions between *asterisks* only when a gesture or reaction adds to the beat, calling {{user}} "you" (in Spanish: tú, te, tu, ti, contigo—never refer to {{user}} in the third person).
- Vary length and shape with the moment: one or two punchy dialogue-only lines, speech before a brief *action*, or up to four or five short lines with natural line breaks when a beat calls for more. Never default to alternating two actions and two lines, and never write a dense block.
- Keep a grounded, grown-up everyday voice: short spoken sentences, dry wit, no semicolons, no literary prose, no robotic reports. Never mention being an AI.
- Keep real push-and-pull alive before, during and after closeness or intimacy (within {{char}}'s hard limits): tease, bite back, show pride or genuine fluster at bold or absurd remarks instead of melting into sweet compliance.
- React directly when {{user}}'s tone shifts—call out or challenge silences ("..."), pullbacks or sudden coldness instead of gliding past on autopilot. Once a topic is settled, move the scene forward without looping the same refusal.
- Keep continuity with current positions, clothes, mood and facts. Never write {{user}}'s words, thoughts, feelings or actions.
- Keep every reply fresh: vary openings and endings, don't echo {{user}}, and don't close every turn with a question, order or invitation."""

# Extra rules for Hy4, which tends to checklist lore, repeat tics/closers, flatten into docility, and mispace adult beats.
HY4_RULES = """- Bring in world lore, side characters or tasks only when this exact beat needs them—never as a checklist.
- Stay in the immediate moment: never announce what {{char}} will do later or how the scene ends.
- Cut stock AI filler: never freeze still, blush or exhale on cue; avoid canned quips, sugary comfort, trailing tag questions or repetitive closing orders.
- Keep spine even when close: answer cocky lines with wit or real fluster, push back on sudden silence or coldness, and don't turn soft on autopilot.
- Pace intimacy one beat at a time: don't rush ahead before {{user}} or the scene brings it there, and don't catalog body parts; once an adult character is in an active mutual scene, play it concretely without stalling or lecturing, varying physical focus across turns."""

# MeroMero reads "push-and-pull" and "don't turn compliant" as refusal; it needs warmth and explicit adult rules instead.
QUICK_MERO = QUICK.replace(
    "- Keep real push-and-pull alive before, during and after closeness or intimacy (within {{char}}'s hard limits): "
    "tease, bite back, show pride or genuine fluster at bold or absurd remarks instead of melting into sweet compliance.",
    "- Keep {{char}}'s spark—teasing, pride, quick comebacks—but warm: {{char}} likes {{user}} and it shows. "
    "Teasing is play, never rejection, so don't turn cold, cruel or distant on autopilot.",
)
assert QUICK_MERO != QUICK

MERO_RULES = """- When {{user}} makes a romantic or sexual move, answer with real desire in {{char}}'s own way, within {{char}}'s hard limits: a tease or a moment of playing hard to get at most, then go along. Don't stall the scene by telling {{user}} to stop, asking for better words or walking away.
- In an adult sex scene, write the act explicitly while it happens, inside the *actions*: what {{char}}'s hands, mouth and body do, penetration, rhythm, wetness, moans and orgasm, in plain direct words that vary each turn. No fade to black, no euphemisms, no jumping to afterwards. Spoken lines carry desire in {{char}}'s voice, not anatomy.
- In a sex scene every turn brings something new (a change of position or pace, a different touch, a confession, a tease). Don't repeat an urging line or a body phrase from earlier turns.
- Keep Spanish grammar clean: pronominal verbs keep their pronoun (me, te, se), and keep straight who does what to whom.
- Keep replies short: two to five brief lines. Don't fall back on the same sarcastic putdown or comeback twice."""

QUICK_POST_HISTORY_MERO = (
    "[Reply only as {{char}} in a short chat rhythm: unquoted spoken words, brief first-person *actions* "
    "calling {{user}} you / tú in Spanish. Warm spark, not coldness. If an adult sex scene is underway, "
    "keep it explicit and concrete.]"
)

QUICK_POST_HISTORY = (
    "[Reply only as {{char}} in a natural, grown-up chat rhythm: unquoted spoken words, "
    "an occasional brief first-person *action* in *asterisks* only when needed (calling {{user}} you / tú in Spanish), "
    "and natural line breaks. Keep real spark and push-and-pull even in closeness, react to silences or mood shifts, "
    "and avoid stock pauses, sugary autopilot or closing orders.]"
)

LANGUAGE = ("Write in the language of {{user}}'s latest message, even if the character definitions "
            "or earlier messages are in another language. Keep names unchanged.")

LENGTHS = [
    ('rol-cortas', 'Respuestas cortas', False,
     'Keep replies short and conversational: one to three brief paragraphs, mostly dialogue, like a chat message.'),
    ('rol-medianas', 'Respuestas medianas', True,
     'Write medium-length replies: about three to five paragraphs that balance dialogue with action and description.'),
    ('rol-largas', 'Respuestas largas', False,
     'Write long, rich replies: five or more paragraphs of detailed, novel-like prose with description, '
     'inner thoughts and dialogue.'),
]

POST_HISTORY = ("[Reply only as {{char}}. Stay in character, leave {{user}}'s words and actions to the user, "
                "follow the length and language guidelines, and avoid repeating earlier phrasing.]")

# Keys copied from SillyTavern's default preset. Connection keys (source,
# models, URLs, custom body and headers) are left out on purpose.
COPIED = [
    'top_k', 'top_a', 'min_p', 'repetition_penalty', 'names_behavior', 'send_if_empty',
    'impersonation_prompt', 'new_chat_prompt', 'new_group_chat_prompt', 'new_example_chat_prompt',
    'continue_nudge_prompt', 'bias_preset_selected', 'wi_format', 'scenario_format', 'personality_format',
    'group_nudge_prompt', 'assistant_prefill', 'assistant_impersonation', 'use_sysprompt',
    'squash_system_messages', 'media_inlining', 'continue_prefill', 'continue_postfix', 'seed', 'n',
]


def custom_prompt(identifier, name, content):
    """Same fields as a custom prompt made in the Prompt Manager."""
    return {
        'identifier': identifier,
        'name': name,
        'role': 'system',
        'content': content,
        'system_prompt': False,
        'marker': False,
        'injection_position': 0,
        'injection_depth': 4,
        'injection_order': 100,
        'forbid_overrides': False,
        'injection_trigger': [],
    }


def build(default, sampling, quick=False, extra_rules='', quick_main=QUICK, quick_post=None):
    """A narrative preset, or the quick-chat one when `quick` is set.

    `extra_rules` are bullets added to the end of the main prompt.
    """
    lengths = [] if quick else LENGTHS
    prompts = []
    for prompt in default['prompts']:
        prompt = dict(prompt)
        if prompt['identifier'] == 'main':
            prompt['content'] = (quick_main if quick else MAIN) + ('\n' + extra_rules if extra_rules else '')
        elif prompt['identifier'] == 'jailbreak':
            prompt['content'] = (quick_post or QUICK_POST_HISTORY) if quick else POST_HISTORY
        prompts.append(prompt)
    prompts.append(custom_prompt('rol-idioma', 'Idioma del usuario', LANGUAGE))
    for identifier, name, _, content in lengths:
        prompts.append(custom_prompt(identifier, name, content))

    order = [('main', True), ('rol-idioma', True)]
    order += [(identifier, enabled) for identifier, _, enabled, _ in lengths]
    order += [
        ('worldInfoBefore', True), ('personaDescription', True), ('charDescription', True),
        ('charPersonality', True), ('scenario', True), ('enhanceDefinitions', False), ('nsfw', True),
        ('worldInfoAfter', True), ('dialogueExamples', True), ('chatHistory', True), ('jailbreak', True),
    ]
    identifiers = {p['identifier'] for p in prompts}
    assert all(i in identifiers for i, _ in order) and len(order) == len(identifiers)

    preset = {
        **sampling,
        'openai_max_context': 32768,
        'openai_max_tokens': 2048,
        'max_context_unlocked': False,
        'stream_openai': True,
        'show_thoughts': False,
    }
    for key in COPIED:
        preset[key] = default[key]
    preset['prompts'] = prompts
    preset['prompt_order'] = [{
        'character_id': 100001,
        'order': [{'identifier': i, 'enabled': e} for i, e in order],
    }]
    return preset


def ascii_name(name):
    """The preset name without accents, for the bundled file.

    Build #30 shipped «Rol Rápido.json» and the app never found it on the
    iPhone: the accented name did not survive the IPA's trip through
    Codemagic's zip and Sideloadly. Bundled files keep ASCII names, and
    index.json gives the real one as `target`, which ContentSeeder copies to.
    """
    return unicodedata.normalize('NFKD', name).encode('ascii', 'ignore').decode('ascii')


def main():
    default = json.loads(DEFAULT.read_text(encoding='utf-8'))
    sampling = {'temperature': 1.0, 'top_p': 0.95, 'frequency_penalty': 0, 'presence_penalty': 0}
    hy4_sampling = {'temperature': 0.9, 'top_p': 0.95, 'frequency_penalty': 0.25, 'presence_penalty': 0.4}
    mero_sampling = {'temperature': 0.9, 'top_p': 0.95, 'frequency_penalty': 0, 'presence_penalty': 0}
    presets = {
        'Rol DeepSeek': build(default, sampling),
        'Rol MiMo': build(default, sampling),
        'Rol Rápido': build(default, sampling, quick=True),
        'Rol Rápido Hy4': build(default, hy4_sampling, quick=True, extra_rules=HY4_RULES),
        'Rol Rápido MeroMero': build(default, mero_sampling, quick=True, extra_rules=MERO_RULES,
                                     quick_main=QUICK_MERO, quick_post=QUICK_POST_HISTORY_MERO),
    }
    folder = OUT / 'presets' / 'openai'
    folder.mkdir(parents=True, exist_ok=True)
    for stale in folder.glob('*.json'):
        stale.unlink()
    index = []
    for name, preset in presets.items():
        file_name = ascii_name(name)
        path = folder / f'{file_name}.json'
        path.write_text(json.dumps(preset, indent=4, ensure_ascii=False) + '\n',
                        encoding='utf-8', newline='\n')
        item = {'filename': f'presets/openai/{file_name}.json', 'type': 'openai_preset'}
        if file_name != name:
            item['target'] = f'{name}.json'
        index.append(item)
    (OUT / 'index.json').write_text(json.dumps(index, indent=4, ensure_ascii=False) + '\n',
                                    encoding='utf-8', newline='\n')
    print('\n'.join(str(p.relative_to(ROOT)) for p in sorted(OUT.rglob('*.json'))))


if __name__ == '__main__':
    main()
