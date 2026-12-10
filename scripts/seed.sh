#!/usr/bin/env bash
# Наполняет стенд демо-рецептами и собирает меню на текущую неделю.
# Использование: BASE_URL=http://<alb-ip> bash scripts/seed.sh
set -euo pipefail
BASE_URL="${BASE_URL:?укажи BASE_URL=http://<alb-ip>}"
WEEK="${WEEK:-$(date +%G-W%V)}"

post() {
  curl -sf -X POST "$BASE_URL/api/recipes" -H 'Content-Type: application/json' -d "$1" >/dev/null
  echo "  + $(echo "$1" | head -c 60)…"
}

echo "== рецепты"
post '{"title":"Паста карбонара","description":"Классика на скорую руку: гуанчале, яйца, пекорино.","tags":["ужин","паста","быстро"],"servings":2,"time_min":25,"ingredients":[{"name":"Спагетти","qty":200,"unit":"г"},{"name":"Гуанчале","qty":100,"unit":"г"},{"name":"Яйца","qty":2,"unit":"шт"},{"name":"Пекорино","qty":50,"unit":"г"},{"name":"Чёрный перец","qty":null,"unit":null}],"steps":["Поставить варить пасту","Обжарить гуанчале","Смешать яйца с сыром","Соединить пасту, гуанчале и соус"]}'
post '{"title":"Суп-пюре из тыквы","description":"Осенний суп с тыквой, сливками и имбирём.","tags":["суп","осень","вегетарианское"],"servings":4,"time_min":40,"ingredients":[{"name":"Тыква","qty":800,"unit":"г"},{"name":"Сливки","qty":200,"unit":"мл"},{"name":"Лук","qty":1,"unit":"шт"},{"name":"Имбирь","qty":10,"unit":"г"},{"name":"Оливковое масло","qty":2,"unit":"ст. л."}],"steps":["Обжарить лук и имбирь","Добавить тыкву и варить 20 минут","Пробить блендером","Влить сливки и прогреть"]}'
post '{"title":"Салат с киноа и авокадо","description":"Сытный салат на обед, заправка — лайм и масло.","tags":["салат","обед","здоровое"],"servings":2,"time_min":20,"ingredients":[{"name":"Киноа","qty":150,"unit":"г"},{"name":"Авокадо","qty":1,"unit":"шт"},{"name":"Помидоры черри","qty":150,"unit":"г"},{"name":"Лайм","qty":1,"unit":"шт"},{"name":"Оливковое масло","qty":2,"unit":"ст. л."}],"steps":["Промыть и сварить киноа","Нарезать авокадо и томаты","Смешать, заправить соком лайма и маслом"]}'
post '{"title":"Курица терияки с рисом","description":"Домашняя версия терияки: соевый соус, мёд, имбирь.","tags":["ужин","азиатское","курица"],"servings":2,"time_min":35,"ingredients":[{"name":"Куриное филе","qty":400,"unit":"г"},{"name":"Рис","qty":150,"unit":"г"},{"name":"Соевый соус","qty":4,"unit":"ст. л."},{"name":"Мёд","qty":2,"unit":"ст. л."},{"name":"Семена кунжута","qty":1,"unit":"ст. л."}],"steps":["Сварить рис","Обжарить курицу до корочки","Добавить соус и мёд, уварить","Посыпать кунжутом"]}'
post '{"title":"Оладьи на завтрак","description":"Пышные кефирные оладьи, подавать с вареньем.","tags":["завтрак","выпечка"],"servings":3,"time_min":25,"ingredients":[{"name":"Кефир","qty":400,"unit":"мл"},{"name":"Мука","qty":300,"unit":"г"},{"name":"Яйца","qty":2,"unit":"шт"},{"name":"Сахар","qty":2,"unit":"ст. л."},{"name":"Сода","qty":0.5,"unit":"ч. л."}],"steps":["Смешать кефир, яйца и сахар","Добавить муку и соду","Жарить на разогретой сковороде"]}'
post '{"title":"Гречка с грибами","description":"Простой гарнир или самостоятельное блюдо.","tags":["ужин","вегетарианское"],"servings":2,"time_min":30,"ingredients":[{"name":"Гречка","qty":200,"unit":"г"},{"name":"Шампиньоны","qty":300,"unit":"г"},{"name":"Лук","qty":1,"unit":"шт"},{"name":"Сливочное масло","qty":30,"unit":"г"}],"steps":["Отварить гречку","Обжарить лук и грибы","Смешать и прогреть"]}'
post '{"title":"Тост с сыром и томатом","description":"Завтрак за пять минут.","tags":["завтрак","быстро"],"servings":1,"time_min":5,"ingredients":[{"name":"Хлеб","qty":2,"unit":"ломтя"},{"name":"Сыр","qty":40,"unit":"г"},{"name":"Помидор","qty":1,"unit":"шт"}],"steps":["Подсушить хлеб","Расплавить сыр","Выложить томат, посолить"]}'

echo "== меню на $WEEK"
IDS=$(curl -sf "$BASE_URL/api/recipes" | tr ',' '\n' | grep -o '"id":"[^"]*"' | cut -d'"' -f4 | head -7)
mapfile -t ID_ARR <<< "$IDS"

days='{'
labels=(mon tue wed thu fri sat sun)
for i in "${!labels[@]}"; do
  id="${ID_ARR[$i]:-}"
  if [ -z "$id" ]; then continue; fi
  [ "$i" -gt 0 ] && days+=','
  days+="\"${labels[$i]}\":{\"recipe_ids\":[\"$id\"],\"dishes\":[]}"
done
days+='}'

curl -sf -X PUT "$BASE_URL/api/menu/$WEEK" -H 'Content-Type: application/json' \
  -d "{\"days\": $days}" >/dev/null
echo "  меню сохранено"

echo "== PDF"
curl -sf -X POST "$BASE_URL/api/menu/$WEEK/purchases" -H 'Content-Type: application/json' -d '{}'
echo
