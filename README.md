# Петербургский Дневник (SwiftUI · iOS 26/27 Liquid Glass)

Нативный iOS-клиент (`iOS 18+` с полной поддержкой `iOS 26/27 Liquid Glass`, оптимизирован под 5.4" `iPhone 13 mini`) для электронного дневника `dnevnik2.petersburgedu.ru` / `esa.petersburgedu.ru`.

## Возможности
- **Liquid Glass (iOS 26/27) по официальным гайдлайнам Apple 2026:** нативный плавающий `TabView` с перетаскиваемой стеклянной лупой и сворачиванием при прокрутке (`.tabBarMinimizeBehavior(.onScrollDown)`), нижняя живая панель текущего/следующего урока (`.tabViewBottomAccessory`) на точном `TimelineView(.explicit(...))`, нативные сегментные пилюли и ползунки с деформируемой стеклянной каплей, мягкие края прокрутки сверху и снизу (`.scrollEdgeEffectStyle(.soft, for: .vertical)`), `.buttonStyle(.glassProminent)` / `.glass` и 100% автоматическое следование системной прозрачности iOS («Прозрачное / Тонированное», Reduce Transparency, Increase Contrast, Reduce Motion) без дублирования системных настроек.
- **Интерактивные виджеты и экран блокировки:** отметка ДЗ выполненным прямо с экрана «Домой» (`Button(intent: ToggleHomeworkWidgetIntent)`), синхронизация с приложением через App Group и Live Activity на нативном системном Liquid Glass без тёмных костылей.
- **Флагманский iOS-интерфейс без следов Android:**
  - **Дневник** (Apple Calendar + Things 3 + Structured): круглая лента дат с автоподгрузкой, свайпы влево/вправо между днями, временная шкала с реальным временем начала уроков и отметкой ДЗ в 1 тап.
  - **План ДЗ** (Apple Reminders): живой бейдж оставшихся ДЗ на завтра, кольцо прогресса дня и нативные свайпы по заданиям.
  - **Оценки** (Apple Health + Apple Stocks): кольцо общего среднего балла под школьный порог `4,60`, мини-графики динамики в списке, отдельный экран предмета с интерактивным скроллингом пальцем по графику (`chartXSelection`), распределением оценок и симуляторами.
  - **Уроки** (Flighty + Structured): карточка текущего урока с живым таймером, круглая полоска дней недели со свайпами и автоматические плашки перемен между уроками.
  - **Питание** (Apple Wallet): карточка школьного баланса с кнопкой перевода из чистого стекла (`Glass.clear`), категоризованные покупки и лента СКУД.
  - **Профиль и настройки** (Apple Health / App Store): модальный лист по тапу на аватар-монограмму в правом верхнем углу.
- **Taptic Engine (`CoreHaptics`):** собственный `CHHapticEngine` с уникальными вибропрофилями (`tap`, `navigation`, `toggleOn/Off`, `taskComplete`, `gradeUpgrade`, `copySuccess`, `confirm`, `refreshSnap`) и 3 режимами (`Чёткий` / `Мягкий` / `Системный`) + интерактивная панель теста в Настройках.
- **Виджеты (WidgetKit):** виджеты **«Следующий урок»** и **«Домашка и средний балл»** для экрана «Домой», экрана блокировки (`accessoryRectangular`, `accessoryCircular`, `accessoryInline`) и режима StandBy.
- **Live Activities и Dynamic Island (`ActivityKit`):** живой отсчёт текущего/следующего урока на экране блокировки, в StandBy и на Dynamic Island.
- **Пункт управления, Siri, Spotlight и Quick Actions:**
  - Кнопки **«План ДЗ»** и **«Живой урок»** в Пункте управления и на экране блокировки (`ControlWidget`).
  - Голосовые команды **Siri / Команды** (`AppShortcutsProvider`): ДЗ на завтра, текущий урок, средний балл, быстрый запуск плана.
  - Индексация **Spotlight** (`CoreSpotlight`) по предметам, ДЗ и оценкам + 4 быстрые команды по долгому нажатию на иконку.
- **Графики и защита:** динамика среднего балла на **Swift Charts**, «Поделиться» ДЗ (`ShareLink`), вложения через **QuickLook** и блокировка по **Face ID** (`LocalAuthentication`).
- **Дневник, оценки и питание:** вход по email/ЕСИА/токену (Keychain + `sso-key`), умный перенос ДЗ к уроку, 23 коэффициента работ, симуляторы оценок, расписание, СКУД и переводы между кошельками питания.

## Сборка `.ipa` без Mac (через GitHub Actions `macos-26`)
1. Отправьте проект в приватный GitHub-репозиторий.
2. Воркфлоу **Actions -> Build PaperlessDiary (.ipa)** (`runs-on: macos-26`) прогонит `swift test`, сгенерирует проект через `xcodegen generate` (основное приложение + встраиваемое расширение `PaperlessDiaryWidgets.appex`) и соберёт `PaperlessDiary-unsigned.ipa`.
3. Установка на `iPhone 13 mini`: через **SideStore / AltStore** (бесплатно) или **Feather / ESign** (если есть сертификат подписи).
4. Для автоматической подписи в Actions добавьте Secrets `IOS_P12_BASE64`, `IOS_P12_PASSWORD` и `IOS_MOBILEPROVISION_BASE64`.
