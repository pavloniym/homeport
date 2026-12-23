<p align="center">
  <img src="docs/images/harbor.svg" width="100%" alt="Homeport — экран и SSH в локальной сети. macOS 13 и новее, Apple Silicon и Intel.">
</p>

<p align="center">
  <a href="https://github.com/pavloniym/homeport/releases/download/v2.0.0/Homeport-2.0.0.dmg"><strong>Скачать Homeport 2.0 для Mac</strong></a>
  &nbsp; · &nbsp;
  <a href="#быстрый-старт">Быстрый старт</a>
  &nbsp; · &nbsp;
  <a href="docs/guide.md">Руководство</a>
  &nbsp; · &nbsp;
  <a href="#сборка">Сборка</a>
</p>

**Homeport** открывает экран и SSH другого Mac в домашней сети. Он находит устройства через Bonjour и умеет отправлять пакет Wake-on-LAN. Оба Mac должны находиться в одной локальной IPv4-подсети по Wi-Fi или Ethernet.

<p align="center">
  <img src="docs/images/connected.png" width="600" alt="Homeport на рабочем Mac. Доступны рабочий стол, SSH и пробуждение.">
</p>

## Быстрый старт

1. Скачайте [DMG для Apple Silicon и Intel](https://github.com/pavloniym/homeport/releases/download/v2.0.0/Homeport-2.0.0.dmg) на оба Mac. Перетащите Homeport в «Программы». Для первого запуска см. [проверку сборки](docs/guide.md#установка).
2. **На домашнем Mac** откройте «Этот Mac» и настройте общий доступ к экрану для своей учётной записи. Для SSH дополнительно включите «Удалённый вход».
3. **На рабочем Mac** откройте «Подключиться», выберите устройство, сверьте IP и сохраните. Если устройства нет в списке, введите IP вручную или перенесите данные кнопками «Скопировать данные» и «Вставить данные».
4. Нажмите **«Открыть экран»** или **«Открыть SSH»**. Подтвердите действие на этом Mac и войдите в учётную запись домашнего Mac.

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <strong>Подключиться</strong><br><br>
      <a href="docs/images/nearby.png"><img src="docs/images/nearby.png" alt="Поиск устройств в домашней сети"></a>
    </td>
    <td width="50%" align="center" valign="top">
      <strong>Этот Mac</strong><br><br>
      <a href="docs/images/station.png"><img src="docs/images/station.png" alt="Адрес Mac, системные службы и питание"></a>
    </td>
  </tr>
</table>

## Что изменилось в 2.0

- Две вкладки. Один сохранённый Mac. Подключение только по локальному IPv4.
- В приложении нет интернет-туннеля, ретрансляторов, приглашений и фонового сервера.
- Системные приложения macOS отвечают за экран, SSH и вход в учётную запись. Homeport не хранит пароли.
- [Пробуждение и закрытая крышка](docs/guide.md#питание-и-сон) зависят от модели Mac, питания и адаптера.

При обновлении с 1.x **завершите старую версию на обоих Mac** перед заменой. Добавьте домашний Mac заново. Старая привязка больше не используется.

> [!IMPORTANT]
> Homeport проверяет локальный маршрут. Настройки доступа к системным службам остаются под управлением macOS. Ограничьте список пользователей и проверьте настройки маршрутизатора. [Подробнее о границах защиты](docs/guide.md#границы-защиты).

## Сборка

Нужны macOS 13+ и инструменты разработчика Apple со Swift 5.9 или новее. Основное приложение собирается из Swift без сторонних пакетов.

```sh
git clone https://github.com/pavloniym/homeport.git
cd homeport
./Scripts/build.sh
open dist/Homeport.app
```

Скрипт создаёт универсальное приложение, ZIP и SHA-256 в `dist/`. Для сборки установочного образа дополнительно нужен [dmgbuild](https://pypi.org/project/dmgbuild/2.0.0/). Он используется только при упаковке.

```sh
python3 -m venv .build/packaging
.build/packaging/bin/python -m pip install dmgbuild==2.0.0
PATH="$PWD/.build/packaging/bin:$PATH" ./Scripts/build.sh --dmg
```
