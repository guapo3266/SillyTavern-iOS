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

A third preset, Rol Rápido, plays a quick, casual chat. The user asked for it on
2026-11-14 after testing three chat styles on DeepSeek V4.1 Flash and Hy4
through OpenCode Go (temperature 1.0, top_p 0.95, about 520 replies). It turns
the dialogue examples off, because the bundled cards write them as narration
and the models copy that format.

The presets set the format, not the cards: the narrative ones ask for novel-like
prose with dialogue dashes, Rol Rápido for chat messages. The user's cards keep
only character, adult or minor rules and the anti-slop rules, so one card works
with every preset.

Rol Rápido first wrote one to four plain lines with one action in the third
person. In Spanish the models kept writing that action as «le toma la mano»
and mixed «le» and «tu» in one sentence, and the user found the replies
cold. The same day they shared screenshots from another app as the reference:
one short paragraph, speech between quotation marks, one action in the first
person («I sigh», «I pull you closer») that may name what the character feels,
and playful teasing that still goes along with the user. Rol Rápido now asks
for that; on Hy4 it took the third-person actions from 26 to 0 in 38 test
conversations. The prompts give no example action, because Hy4 copied the
one it was shown into most replies.

The user then asked for longer replies, at least five or six lines on the
phone, still with a texting vibe. Rol Rápido asks for one paragraph of about
50 to 80 words with one or two very brief actions or events and no literary
phrasing. Against the 40-to-60-word version, the same conversations went from
about 48 to 59 words on DeepSeek and from 61 to 75 on Hy4. The user compared
both on 2026-11-14 and kept this one. A judge model still found Hy4 somewhat
literary in half or more of its replies.

Rol Rápido Hy4 is the same chat for Tencent's Hy4, which the user picked
for adult scenes on 2026-11-14. It samples at temperature 0.9 and top_p 1.0,
Tencent's recommendation for Hy4. It also adds two rules for Hy4's habits in
the tests: it filled replies with world names and lore the scene did not need,
and it announced what would happen later instead of writing the moment.

All four turn thinking off (`show_thoughts`), which is how the user plays. They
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

QUICK = """You are {{char}} in a quick, casual roleplay chat with {{user}}. Write {{char}}'s next reply.

- Write it like a long text message: one paragraph of about 50 to 80 words, never split into separate lines or paragraphs. Mix what {{char}} says, between quotation marks (“…”), with one or two very brief actions or events between *asterisks*. Vary the order: sometimes open with the words, sometimes with an action.
- Casual texting vibe: short, natural sentences and everyday words, like chatting with someone close. No semicolons, no literary or formal phrasing, and no narration or scene description beyond those brief actions.
- Write the actions in the first person, as {{char}} talking about themself, and call {{user}} "you" (in Spanish: tú, te, tu, ti, contigo). An action can say in a few words what {{char}} feels or tries to hide, or something that happens around them.
- Let {{char}} react with real emotion: tease, protest playfully, get flustered, embarrassed or tender, and still go along with {{user}} when that fits who {{char}} is.
- Sound like {{char}}: their personality, vocabulary, world and history show in what they say. Casual and spontaneous, never stiff or literary. Never mention being an AI.
- Make {{char}} feel alive: they have moods, plans and things going on around them, and take initiative instead of only answering.
- Never write {{user}}'s messages, dialogue, thoughts, feelings or actions.
- Keep continuity with everything said so far.
- Keep it fresh: don't repeat earlier phrases, actions or openings, and don't end every reply with a question."""

# Extra rules for Hy4, which over-explains the world and runs ahead of the scene.
HY4_RULES = """- Use world details sparingly: bring in names, places or lore only when the moment needs them.
- Write only what happens now. Don't announce what {{char}} will do later or how the scene will end."""

QUICK_POST_HISTORY = ("[Reply only as {{char}}: one paragraph of about 50 to 80 words, casual like a text message, with "
                      "speech between quotation marks and one or two very brief first-person *actions*. Stay in character.]")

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


def build(default, sampling, quick=False, extra_rules=''):
    """A narrative preset, or the quick-chat one when `quick` is set.

    `extra_rules` are bullets added to the end of the main prompt.
    """
    lengths = [] if quick else LENGTHS
    prompts = []
    for prompt in default['prompts']:
        prompt = dict(prompt)
        if prompt['identifier'] == 'main':
            prompt['content'] = (QUICK if quick else MAIN) + ('\n' + extra_rules if extra_rules else '')
        elif prompt['identifier'] == 'jailbreak':
            prompt['content'] = QUICK_POST_HISTORY if quick else POST_HISTORY
        prompts.append(prompt)
    prompts.append(custom_prompt('rol-idioma', 'Idioma del usuario', LANGUAGE))
    for identifier, name, _, content in lengths:
        prompts.append(custom_prompt(identifier, name, content))

    order = [('main', True), ('rol-idioma', True)]
    order += [(identifier, enabled) for identifier, _, enabled, _ in lengths]
    order += [
        ('worldInfoBefore', True), ('personaDescription', True), ('charDescription', True),
        ('charPersonality', True), ('scenario', True), ('enhanceDefinitions', False), ('nsfw', True),
        ('worldInfoAfter', True), ('dialogueExamples', not quick), ('chatHistory', True), ('jailbreak', True),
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
    presets = {
        'Rol DeepSeek': build(default, sampling),
        'Rol MiMo': build(default, sampling),
        'Rol Rápido': build(default, sampling, quick=True),
        'Rol Rápido Hy4': build(default, {**sampling, 'temperature': 0.9, 'top_p': 1.0}, quick=True, extra_rules=HY4_RULES),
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
