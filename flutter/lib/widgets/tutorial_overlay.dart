import 'package:flutter/material.dart';

import '../main.dart';
import '../services/player_repository.dart';

/// Обучение при первом входе: тёмная вуаль с «окном» (обводкой) вокруг
/// подсвечиваемого элемента + подсказка с кнопками ПРОПУСТИТЬ/ДАЛЕЕ.
/// Никакие экраны не переделываются — оверлей кладётся поверх.
class TutorialStep {
  final GlobalKey? key; // элемент для обводки (null = просто текст по центру)
  final String title;
  final String text;
  const TutorialStep({this.key, required this.title, required this.text});
}

/// Шаги обучения главного экрана. [keys] может быть null — тогда шаги
/// показываются текстом по центру (например, при повторе из настроек).
List<TutorialStep> mainScreenSteps({Map<String, GlobalKey>? keys}) {
  GlobalKey? k(String id) => keys?[id];
  return [
    TutorialStep(
      key: k('menu'),
      title: 'МЕНЮ',
      text: 'Кнопка «≡ Меню» открывает профиль, инвентарь, облик и настройки.',
    ),
    TutorialStep(
      title: 'ВЕРХНЯЯ ПАНЕЛЬ',
      text: 'Сверху видно твоё золото и руны, уровень и опыт. Уровень растёт '
          'за победы в боях.',
    ),
    TutorialStep(
      key: k('guild'),
      title: 'ГИЛЬДИЯ',
      text: 'Здесь можно вступить в гильдию или создать свою: доска заданий, '
          'арена, зал славы и хранилище.',
    ),
    TutorialStep(
      key: k('tavern'),
      title: 'ТАВЕРНА',
      text: 'В таверне принимают охотничьи задания — за них дают золото и опыт.',
    ),
    TutorialStep(
      key: k('market'),
      title: 'ЛАВКА',
      text: 'В лавке покупают оружие, броню и зелья за золото или руны. '
          'Ненужное можно продать за половину цены.',
    ),
    TutorialStep(
      key: k('bosses'),
      title: 'БОССЫ',
      text: 'Мировые боссы просыпаются по расписанию — сообщение придёт в чат. '
          'За них дают лучшие трофеи.',
    ),
    TutorialStep(
      key: k('map'),
      title: 'КАРТА',
      text: 'На карте Эвории — локации с врагами. Тапни метку, чтобы посмотреть '
          'врагов и пойти в бой. Начинай с тёмного леса!',
    ),
    TutorialStep(
      key: k('chat'),
      title: 'ЧАТ',
      text: 'Общий чат внизу. Тапни по нику игрока, чтобы посмотреть профиль '
          'или написать лично.',
    ),
    const TutorialStep(
      title: 'ГОТОВО!',
      text: 'Это всё. Удачи в Эвории, герой! Обучение можно повторить в '
          'настройках.',
    ),
  ];
}

/// Показать обучение. [onDone] вызывается после последнего шага или пропуска.
Future<void> showTutorial(
  BuildContext context,
  List<TutorialStep> steps, {
  VoidCallback? onDone,
}) {
  return showDialog(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    builder: (_) => _TutorialDialog(steps: steps, onDone: onDone),
  );
}

/// Справочник по разделам: у каждого раздела — своя инструкция (шаги
/// текстом). Показывается при первом открытии раздела, повтор — из
/// настроек («📚 Справочник по разделам»).
const Map<String, List<TutorialStep>> sectionIntros = {
  'Профиль': [
    TutorialStep(
        title: 'ПРОФИЛЬ',
        text: 'Здесь твой персонаж: ник, уровень, титул и характеристики.'),
    TutorialStep(
        title: 'СТАТЫ',
        text: 'За каждый уровень даёшь очки характеристик — вкладывай их в '
            'силу (урон), ловкость (уклонение), выносливость (живучесть) и '
            'мудрость (мана). Они влияют на бои.'),
  ],
  'Инвентарь': [
    TutorialStep(
        title: 'ИНВЕНТАРЬ',
        text: 'Слева —doll-панель с надетым снаряжением и слоты расходников '
            '(зелья быстрого доступа), справа — сумка.'),
    TutorialStep(
        title: 'ЭКИПИРОВКА',
        text: 'Тапни по предмету: НАДЕТЬ, если хватает уровня и статов. '
            'Оружие можно держать в обеих руках, двуручное занимает их обе. '
            'Тап по надетому — СНЯТЬ.'),
    TutorialStep(
        title: 'СТАКИ И ПРОДАЖА',
        text: 'Одинаковые зелья и трофеи лежат одной стопкой (x5). '
            'Продать можно в лавке за половину цены.'),
  ],
  'Лавка': [
    TutorialStep(
        title: 'ЛАВКА',
        text: 'Товары за золото и за руны — две вкладки. Кнопка покупки '
            'неактивна, если не хватает валюты, уровня или статов — там же '
            'написано, чего именно не хватает.'),
    TutorialStep(
        title: 'ПРОДАЖА',
        text: 'Вкладка «Продажа»: продай ненужное за половину цены. '
            'Из стака уходит один предмет, а не вся стопка.'),
  ],
  'Аукцион': [
    TutorialStep(
        title: 'АУКЦИОН',
        text: 'Игроки выставляют лоты, остальные перебивают ставки. '
            'Ставка списывается сразу и возвращается, если её перебили.'),
    TutorialStep(
        title: 'ЛОТЫ',
        text: 'Можно выставить свой предмет и дождаться покупателя. '
            'Следи за окончанием таймера лота.'),
  ],
  'Таверна': [
    TutorialStep(
        title: 'ТАВЕРНА',
        text: 'Здесь берут охотничьи задания: убить несколько врагов — '
            'получишь золото и опыт. Взять можно несколько заданий сразу.'),
  ],
  'Задания': [
    TutorialStep(
        title: 'ЗАДАНИЯ',
        text: 'Задания берутся в двух местах: охотничьи — в Таверне, '
            'а задания для принятия — на Доске заданий в Гильдии.'),
    TutorialStep(
        title: 'ВЫПОЛНЕНИЕ',
        text: 'Выполняй условия и забирай награду. Прогресс обновляется сам. '
            'За задания ещё идут очки заданий гильдии.'),
  ],
  'Карта': [
    TutorialStep(
        title: 'КАРТА ЭВОРИИ',
        text: 'Метка на карте — локация с врагами. Тапни, чтобы увидеть '
            'список врагов, их уровни и трофеи.'),
    TutorialStep(
        title: 'ОСТОРОЖНО',
        text: 'Если твой уровень ниже уровня врагов — кнопка «В БОЙ» '
            'заблокирована с пометкой ОПАСНО. Начинай с тёмного леса, '
            'крепни и иди дальше.'),
  ],
  'Боссы': [
    TutorialStep(
        title: 'МИРОВЫЕ БОССЫ',
        text: 'Боссы просыпаются по расписанию — придёт плашка и объявление '
            'в чат. Пока босс открыт (таймер), бей его всей школой.'),
    TutorialStep(
        title: 'НАГРАДЫ',
        text: 'За мировых боссов дают лучшие трофеи и много золота. '
            'Обычных монстров можно бить в любой момент через «Боссы и монстры».'),
  ],
  'Арена': [
    TutorialStep(
        title: 'АРЕНА',
        text: 'PvP: вызывай игроков на бой. Можно драться на ставку — '
            'золото уходит в эскроу и достаётся победителю.'),
    TutorialStep(
        title: 'ВЫЗОВЫ',
        text: 'Входящий вызов приходит даже когда арена закрыта — '
            'примешь или отклонишь в диалоге.'),
  ],
  'Гильдия': [
    TutorialStep(
        title: 'ГИЛЬДИЯ',
        text: 'Если ты без гильдии — вступи в существующую или создай свою '
            '(до 30 членов). Гильдия — это чат, задания и общие награды.'),
    TutorialStep(
        title: 'ДОСКА ЗАДАНИЙ',
        text: 'Кнопка «📋 ДОСКА ЗАДАНИЙ» — здесь берутся задания для принятия. '
            'Выполняй их — получишь награду и очки заданий гильдии.'),
    TutorialStep(
        title: 'ОЧКИ И РЕЙТИНГ',
        text: 'Задания гильдии приносят очки — они поднимают гильдию в зале '
            'славы. В хранилище члены делятся предметами.'),
  ],
  'Ежедневка': [
    TutorialStep(
        title: 'ЕЖЕДНЕВНАЯ НАГРАДА',
        text: 'Заходи каждый день: календарь дарит золото, руны и предметы. '
            'Пропустишь день — серия начнётся заново.'),
  ],
  'Почта': [
    TutorialStep(
        title: 'ПОЧТА',
        text: 'Системные письма и вложения (награды от администрации, '
            'результаты торгов) приходят сюда.'),
  ],
  'Чат': [
    TutorialStep(
        title: 'ЧАТ',
        text: 'Вкладки: Общий, Торговый, Гильдейский, Система, Личные. '
            'В «Общем» видно все публичные вкладки сразу.'),
    TutorialStep(
        title: 'ЛИЧНЫЕ СООБЩЕНИЯ',
        text: 'Тапни по нику игрока → «Написать» — начнётся личный диалог. '
            'Список диалогов — во вкладке «Личные».'),
  ],
  'Настройки': [
    TutorialStep(
        title: 'НАСТРОЙКИ',
        text: 'Музыка и громкость, размер шрифта чата и интерфейса, '
            'повтор обучения и справочник, выход из аккаунта.'),
  ],
  'Облики': [
    TutorialStep(
        title: 'ОБЛИКИ',
        text: 'Внешний вид персонажа: выбери облик — его увидят другие '
            'игроки в чате и рейтингах.'),
  ],
};

/// Показан ли уже интро-туториал раздела (флаг в профиле, поле tutorials).
bool isSectionIntroSeen(String title) =>
    ((PlayerRepository.instance.data?['tutorials'] as Map<String, dynamic>? ??
        const {}))[title] == true;

Future<void> markSectionIntroSeen(String title) async {
  try {
    final m = Map<String, dynamic>.from(
        PlayerRepository.instance.data?['tutorials'] as Map<String, dynamic>? ??
            const {});
    m[title] = true;
    await PlayerRepository.instance.replaceField('tutorials', m);
  } catch (_) {}
}

/// Показать справочник раздела при первом его открытии (поверх экрана).
Future<void> maybeShowSectionIntro(BuildContext context, String title) async {
  if (sectionIntros[title] == null) return;
  if (isSectionIntroSeen(title)) return;
  // Даём разделу открыться, затем показываем оверлей поверх него.
  await Future.delayed(const Duration(milliseconds: 450));
  if (!context.mounted) return;
  try {
    await showTutorial(context, sectionIntros[title]!);
    await markSectionIntroSeen(title);
  } catch (_) {}
}

/// Отметить «обучение пройдено» — больше не показывать при входе.
Future<void> markTutorialDone() async {
  try {
    await PlayerRepository.instance.replaceField('tutorial_done', true);
    await PlayerRepository.logEvent('tutorial_done');
  } catch (_) {}
}

/// Шаг ведёного тура по живому меню: [action] — программное действие
/// (открыть меню/модуль), [moduleTitle] — шаг завершается возвратом
/// из этого модуля, [advanceOnBurgerOpen] — завершается открытием бургера.
class GuidedStep {
  final GlobalKey? key;
  final String title;
  final String text;
  final String? actionLabel;
  final VoidCallback? action;
  final String? moduleTitle;
  final bool advanceOnBurgerOpen;
  const GuidedStep({
    this.key,
    required this.title,
    required this.text,
    this.actionLabel,
    this.action,
    this.moduleTitle,
    this.advanceOnBurgerOpen = false,
  });
}

/// Оверлей ведёного тура внутри экрана хаба: вуаль с настоящим «окном»
/// (тапы проходят только в подсвеченный элемент, остальное закрыто),
/// пузырь подсказки с кнопками. Живёт в дереве хаба, поэтому при
/// открытии модуля уезжает под него и возвращается после закрытия.
class GuidedTourOverlay extends StatelessWidget {
  final GuidedStep step;
  final int index;
  final int total;
  final VoidCallback onNext;
  final VoidCallback onSkip;
  final VoidCallback onAction;
  const GuidedTourOverlay({
    super.key,
    required this.step,
    required this.index,
    required this.total,
    required this.onNext,
    required this.onSkip,
    required this.onAction,
  });

  Rect? _targetRect() {
    final ctx = step.key?.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Widget _barrier() => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Container(color: const Color(0xD2100A06)),
      );

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final rect = _targetRect();
    const bubbleWidth = 320.0;
    const bubbleGap = 12.0;
    Offset bubblePos;
    if (rect != null) {
      final below = rect.bottom + bubbleGap;
      bubblePos = Offset(
        (screen.width - bubbleWidth) / 2,
        below + 190 <= screen.height ? below : rect.top - bubbleGap - 190,
      );
    } else {
      bubblePos =
          Offset((screen.width - bubbleWidth) / 2, screen.height * 0.38);
    }
    final isLast = index >= total - 1;
    return Stack(
      children: [
        if (rect == null)
          Positioned.fill(child: _barrier())
        else ...[
          Positioned(left: 0, top: 0, right: 0, height: rect.top, child: _barrier()),
          Positioned(left: 0, right: 0, top: rect.bottom, bottom: 0, child: _barrier()),
          Positioned(left: 0, top: rect.top, width: rect.left, height: rect.height, child: _barrier()),
          Positioned(left: rect.right, top: rect.top, width: screen.width - rect.right, height: rect.height, child: _barrier()),
          Positioned.fromRect(
            rect: rect.inflate(6),
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                      color: kGoldColor.withOpacity(0.9), width: 2.5),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
        Positioned(
          left: bubblePos.dx
              .clamp(8.0, (screen.width - bubbleWidth - 8).clamp(8.0, double.infinity))
              .toDouble(),
          top: bubblePos.dy.clamp(8.0, (screen.height - 210).clamp(8.0, double.infinity)).toDouble(),
          child: Container(
            width: bubbleWidth,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFA1A1A1A),
              border:
                  Border.all(color: kGoldColor.withOpacity(0.8), width: 2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${index + 1}/$total • ${step.title}',
                    style: const TextStyle(
                        color: kGoldColor,
                        fontSize: 15,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(step.text,
                    softWrap: true,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 13, height: 1.3)),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: onSkip,
                      child: const Text('ПРОПУСТИТЬ',
                          style: TextStyle(
                              color: Colors.white54, fontSize: 12)),
                    ),
                    const SizedBox(width: 8),
                    if (step.actionLabel != null)
                      ElevatedButton(
                        onPressed: onAction,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2A2A2A),
                          side: BorderSide(
                              color: kGoldColor.withOpacity(0.7)),
                        ),
                        child: Text(step.actionLabel!,
                            style: const TextStyle(
                                color: kGoldColor,
                                fontSize: 13,
                                fontWeight: FontWeight.bold)),
                      )
                    else
                      ElevatedButton(
                        onPressed: onNext,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2A2A2A),
                          side: BorderSide(
                              color: kGoldColor.withOpacity(0.7)),
                        ),
                        child: Text(isLast ? 'ГОТОВО' : 'ДАЛЕЕ',
                            style: const TextStyle(
                                color: kGoldColor,
                                fontSize: 13,
                                fontWeight: FontWeight.bold)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TutorialDialog extends StatefulWidget {
  final List<TutorialStep> steps;
  final VoidCallback? onDone;
  const _TutorialDialog({required this.steps, this.onDone});

  @override
  State<_TutorialDialog> createState() => _TutorialDialogState();
}

class _TutorialDialogState extends State<_TutorialDialog> {
  int _index = 0;

  Rect? _targetRect() {
    final key = widget.steps[_index].key;
    final ctx = key?.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _finish() {
    widget.onDone?.call();
    Navigator.of(context).pop();
  }

  void _next() {
    if (_index >= widget.steps.length - 1) {
      _finish();
      return;
    }
    setState(() => _index++);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final step = widget.steps[_index];
    final target = _targetRect();
    final isLast = _index >= widget.steps.length - 1;

    // Пузырь подсказки: под «окном», если есть место, иначе над ним.
    const bubbleWidth = 320.0;
    const bubbleGap = 12.0;
    Offset bubblePos;
    if (target != null) {
      final below = target.bottom + bubbleGap;
      bubblePos = Offset(
        (screen.width - bubbleWidth) / 2,
        below + 190 <= screen.height ? below : target.top - bubbleGap - 190,
      );
    } else {
      bubblePos = Offset((screen.width - bubbleWidth) / 2, screen.height * 0.38);
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Вуаль с вырезом (обводкой) вокруг подсвеченного элемента.
          Positioned.fill(
            child: CustomPaint(
              painter: _SpotlightPainter(
                target: target,
                onTapThrough: target == null
                    ? null
                    : () {
                        // тап мимо подсветки = дальше
                        _next();
                      },
              ),
            ),
          ),
          // Сам подсвеченный элемент остаётся видимым под вырезом: вуаль
          // рисуется вокруг него, но элемент из нижнего слоя не пропускает
          // тапы — повторный тап по подсветке тоже листает шаг.
          if (target != null)
            Positioned.fromRect(
              rect: target,
              child: GestureDetector(
                onTap: _next,
                child: const SizedBox.expand(),
              ),
            ),
          Positioned(
            left: bubblePos.dx.clamp(8.0, screen.width - bubbleWidth - 8)
                .toDouble(),
            top: bubblePos.dy.clamp(8.0, screen.height - 210).toDouble(),
            child: Container(
              width: bubbleWidth,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFA1A1A1A),
                border:
                    Border.all(color: kGoldColor.withOpacity(0.8), width: 2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${_index + 1}/${widget.steps.length} • ${step.title}',
                      style: const TextStyle(
                          color: kGoldColor,
                          fontSize: 15,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Text(step.text,
                      softWrap: true,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 13, height: 1.3)),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _finish,
                        child: const Text('ПРОПУСТИТЬ',
                            style: TextStyle(
                                color: Colors.white54, fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _next,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2A2A2A),
                          side: BorderSide(
                              color: kGoldColor.withOpacity(0.7)),
                        ),
                        child: Text(isLast ? 'ГОТОВО' : 'ДАЛЕЕ',
                            style: const TextStyle(
                                color: kGoldColor,
                                fontSize: 13,
                                fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Тёмная вуаль с «дыркой» и золотой обводкой вокруг [target].
class _SpotlightPainter extends CustomPainter {
  final Rect? target;
  final VoidCallback? onTapThrough;

  _SpotlightPainter({required this.target, this.onTapThrough});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xD2100A06);
    if (target == null) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    final path = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(
          RRect.fromRectAndRadius(target!.inflate(6), const Radius.circular(10)))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, paint);
    // Золотая обводка «окна».
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = kGoldColor.withOpacity(0.9);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            target!.inflate(6), const Radius.circular(10)),
        border);
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter old) =>
      old.target != target;
}
