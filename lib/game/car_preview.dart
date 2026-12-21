import 'dart:async';
import 'dart:math';

import 'package:flame_3d/camera.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import 'entities/car_models.dart';
import 'world/facade.dart' show srgbToLinear;

// ---------------------------------------------------------------------------
// Мини-сцена для карточки экрана «Выбери машину» после заставки
// (20 дек 2026, требование игрока: «на миниатюрах покажи просто реальные
// модели машин»). Вместо эмодзи — настоящая 3D-модель кузова: тот же
// объект [Model], что уже загружен MoscowGame.onLoad (разделять модели
// безопасно: у flame_3d нет dispose-пути ресурсов, а у каждой игры свой
// GraphicsDevice и свои render-проходы — параллельный рендер двух
// FlameGame3D в одном кадре проверен на архитектуре backend'а).
//
// Машина медленно вращается «на поворотном круге» (якорь модели — центр
// по XZ, низ на y=0 — конвенция наших GLB), камера стоит на 3/4-виде
// спереди-справа и сверху. Свет — как в городе: ambient + точечное
// «солнце» на (25, 55, 25) с той же интенсивностью.
// ---------------------------------------------------------------------------

class CarPreviewGame extends FlameGame3D<World3D, CameraComponent3D> {
  CarPreviewGame({required this.spec, required this.bodyModel})
      : super(world: World3D(), camera: CameraComponent3D(fovY: 40));

  /// Описание машины — габарит shadowSize задаёт дистанцию камеры.
  final CarModelSpec spec;

  /// Модель кузова, общая с игрой (загружена в MoscowGame.onLoad).
  final Model bodyModel;

  ModelComponent? _body;
  double _angle = 0;

  /// Скорость поворота «круга», рад/с (~12.5 с на полный оборот).
  static const double _turnSpeed = 0.5;

  @override
  FutureOr<void> onLoad() async {
    await super.onLoad();
    // Свет — как в городской сцене (MoscowGame): ambient + точечное солнце.
    // addLight помечен @internal, публичного пути к свету мира нет.
    // ignore: invalid_use_of_internal_member
    world.addLight(
      Light(
        position: Vector3.zero(),
        source: AmbientLight(
          color: const Color(0xFFFFFFFF),
          intensity: 3.4,
        ),
      ),
    );
    // ignore: invalid_use_of_internal_member
    world.addLight(
      Light(
        position: Vector3(25, 55, 25),
        source: PointLight(
          color: srgbToLinear(const Color(0xFFFFF4E0)),
          intensity: 8000,
        ),
      ),
    );
    final body = ModelComponent(model: bodyModel);
    _body = body;
    world.add(body);
    _frameCamera();
  }

  /// Камера на 3/4-виде спереди-справа и сверху (морда машины смотрит в
  /// +Z — конвенция GLB). Дистанция — из длины кузова (shadowSize.z):
  /// в кадр должна влезать диагональ вращающейся машины с запасом.
  void _frameCamera() {
    final double dist = (spec.shadowSize.z / 2 + 0.8) / tan(20 * pi / 180);
    const double dx = 0.72, dy = 0.42, dz = 1.0;
    final double len = sqrt(dx * dx + dy * dy + dz * dz);
    camera.target.setValues(0, 0.75, 0);
    camera.position.setValues(
      dx / len * dist,
      0.75 + dy / len * dist,
      dz / len * dist,
    );
  }

  @override
  void update(double dt) {
    super.update(dt);
    _angle += dt * _turnSpeed;
    // Мутация существующего NotifyingQuaternion (тот же путь, что у колёс
    // в Car): Transform3D подписан на изменения и пересчитает матрицу.
    final body = _body;
    if (body != null) {
      body.rotation.setAxisAngle(Vector3(0, 1, 0), _angle);
    }
  }
}
