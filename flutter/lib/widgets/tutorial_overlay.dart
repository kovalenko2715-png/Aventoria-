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

/// Отметить «обучение пройдено» — больше не показывать при входе.
Future<void> markTutorialDone() async {
  try {
    await PlayerRepository.instance.replaceField('tutorial_done', true);
  } catch (_) {}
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
