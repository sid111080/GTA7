"""
Змейка (Snake) на Python + pygame
Управление: стрелки или WASD, P — пауза, R — рестарт, ESC — выход
Установка: pip install pygame
Запуск:    python snake_game.py
"""

import random
import sys

import pygame

# ---------- Настройки ----------
CELL = 24                 # размер клетки в пикселях
GRID_W, GRID_H = 28, 22   # размер поля в клетках
WIDTH, HEIGHT = CELL * GRID_W, CELL * GRID_H
PANEL = 60                # высота панели со счётом
FPS_START = 10            # начальная скорость (ходов в секунду)
FPS_MAX = 22

BG = (24, 26, 34)
GRID_COLOR = (32, 35, 45)
SNAKE_HEAD = (120, 220, 120)
SNAKE_BODY = (70, 170, 90)
FOOD_COLOR = (230, 80, 80)
TEXT_COLOR = (235, 235, 235)
PANEL_COLOR = (18, 20, 26)

DIRS = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}
KEYMAP = {
    pygame.K_UP: "up", pygame.K_w: "up",
    pygame.K_DOWN: "down", pygame.K_s: "down",
    pygame.K_LEFT: "left", pygame.K_a: "left",
    pygame.K_RIGHT: "right", pygame.K_d: "right",
}
OPPOSITE = {"up": "down", "down": "up", "left": "right", "right": "left"}


class Game:
    def __init__(self):
        self.reset()

    def reset(self):
        cx, cy = GRID_W // 2, GRID_H // 2
        self.snake = [(cx - i, cy) for i in range(3)]   # голова — первый элемент
        self.direction = "right"
        self.next_direction = "right"
        self.score = 0
        self.grow = 0
        self.game_over = False
        self.paused = False
        self.speed = FPS_START
        self.food = self.spawn_food()

    def spawn_food(self):
        free = [(x, y) for x in range(GRID_W) for y in range(GRID_H)
                if (x, y) not in self.snake]
        return random.choice(free) if free else None

    # ---------- Логика ----------
    def change_direction(self, d):
        # запрещаем разворот на 180 градусов
        if d != OPPOSITE[self.direction]:
            self.next_direction = d

    def step(self):
        if self.game_over or self.paused:
            return

        self.direction = self.next_direction
        dx, dy = DIRS[self.direction]
        hx, hy = self.snake[0]
        new_head = (hx + dx, hy + dy)

        # столкновение со стеной
        if not (0 <= new_head[0] < GRID_W and 0 <= new_head[1] < GRID_H):
            self.game_over = True
            return

        # столкновение с собой (хвост в этот ход уходит, поэтому исключаем его)
        body = self.snake if self.grow > 0 else self.snake[:-1]
        if new_head in body:
            self.game_over = True
            return

        self.snake.insert(0, new_head)
        if self.grow > 0:
            self.grow -= 1
        else:
            self.snake.pop()

        if new_head == self.food:
            self.score += 10
            self.grow += 1
            self.speed = min(FPS_MAX, FPS_START + self.score // 30)
            self.food = self.spawn_food()
            if self.food is None:          # поле заполнено — победа
                self.game_over = True

    # ---------- Отрисовка ----------
    def draw(self, screen, font, big_font):
        screen.fill(BG)

        # сетка
        for x in range(0, GRID_W + 1, 2):
            pygame.draw.line(screen, GRID_COLOR, (x * CELL, 0), (x * CELL, HEIGHT))
        for y in range(0, GRID_H + 1, 2):
            pygame.draw.line(screen, GRID_COLOR, (0, y * CELL), (WIDTH, y * CELL))

        # еда
        if self.food:
            r = CELL // 2 - 3
            center = (self.food[0] * CELL + CELL // 2, self.food[1] * CELL + CELL // 2)
            pygame.draw.circle(screen, FOOD_COLOR, center, r)

        # змейка
        for i, (x, y) in enumerate(self.snake):
            color = SNAKE_HEAD if i == 0 else SNAKE_BODY
            rect = pygame.Rect(x * CELL + 1, y * CELL + 1, CELL - 2, CELL - 2)
            pygame.draw.rect(screen, color, rect, border_radius=6)

        # панель со счётом
        pygame.draw.rect(screen, PANEL_COLOR, (0, HEIGHT, WIDTH, PANEL))
        screen.blit(font.render(f"Счёт: {self.score}", True, TEXT_COLOR), (16, HEIGHT + 18))
        screen.blit(font.render(f"Длина: {len(self.snake)}", True, TEXT_COLOR), (200, HEIGHT + 18))
        screen.blit(font.render("Стрелки/WASD · P — пауза · R — заново · ESC — выход",
                                True, (150, 150, 160)), (340, HEIGHT + 20))

        if self.paused and not self.game_over:
            self.center_text(screen, big_font, "ПАУЗА", "Нажмите P, чтобы продолжить")
        elif self.game_over:
            won = self.food is None
            self.center_text(screen, big_font,
                             "ПОБЕДА!" if won else "ИГРА ОКОНЧЕНА",
                             f"Счёт: {self.score}   ·   R — заново, ESC — выход")

    def center_text(self, screen, font, title, subtitle):
        overlay = pygame.Surface((WIDTH, HEIGHT + PANEL), pygame.SRCALPHA)
        overlay.fill((0, 0, 0, 150))
        screen.blit(overlay, (0, 0))
        t = font.render(title, True, (255, 255, 255))
        s = font.render(subtitle, True, (220, 220, 220))
        screen.blit(t, t.get_rect(center=(WIDTH // 2, HEIGHT // 2 - 30)))
        screen.blit(s, s.get_rect(center=(WIDTH // 2, HEIGHT // 2 + 30)))


def main():
    pygame.init()
    pygame.display.set_caption("Змейка")
    screen = pygame.display.set_mode((WIDTH, HEIGHT + PANEL))
    clock = pygame.time.Clock()
    font = pygame.font.SysFont("arial", 22)
    big_font = pygame.font.SysFont("arial", 52, bold=True)

    game = Game()
    move_timer = 0.0

    while True:
        dt = clock.tick(60) / 1000.0

        for event in pygame.event.get():
            if event.type == pygame.QUIT:
                pygame.quit(); sys.exit()
            if event.type == pygame.KEYDOWN:
                if event.key in KEYMAP:
                    game.change_direction(KEYMAP[event.key])
                elif event.key == pygame.K_p:
                    game.paused = not game.paused
                elif event.key == pygame.K_r:
                    game.reset()
                elif event.key == pygame.K_ESCAPE:
                    pygame.quit(); sys.exit()

        # движение с фиксированной частотой ходов
        move_timer += dt
        step_interval = 1.0 / game.speed
        while move_timer >= step_interval:
            move_timer -= step_interval
            game.step()

        game.draw(screen, font, big_font)
        pygame.display.flip()


if __name__ == "__main__":
    main()