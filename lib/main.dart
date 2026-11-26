import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

void main() {
  runApp(const BleachTDApp());
}

class BleachTDApp extends StatelessWidget {
  const BleachTDApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bleach: Soul Defense',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF12141D),
      ),
      home: const MenuScreen(),
    );
  }
}

// ==========================================
// CONFIGURAÇÕES GERAIS
// ==========================================

const double kWaveBreakSeconds = 7.0; // intervalo entre waves
const int kMapChangeEvery = 4; // muda o mapa a cada N waves
const int kCoinsPerWave = 2; // moedas Kan por wave concluída
const double kCellTarget = 36.0; // tamanho aproximado (px) de cada bloco do grid

// Poder especial da Orihime (separado das torres)
const int kOrihimeCost = 350; // custo em Reiatsu (caro!)
const double kOrihimeCooldown = 30.0; // recarga em segundos
const Color kOrihimeColor = Color(0xFFFFB74D);

// Vida base das torres (cada nível extra soma kTowerHpPerLevel)
const double kTowerBaseHp = 120.0;
const double kTowerHpPerLevel = 40.0;

// Mapas (waypoints normalizados 0..1, sempre em linhas retas horizontais/verticais).
const List<List<Offset>> kMaps = [
  // Mapa 1 (waves 1-4)
  [
    Offset(0.0, 0.2),
    Offset(0.25, 0.2),
    Offset(0.25, 0.75),
    Offset(0.6, 0.75),
    Offset(0.6, 0.3),
    Offset(0.85, 0.3),
    Offset(0.85, 0.85),
    Offset(1.0, 0.85),
  ],
  // Mapa 2 (waves 5-8): serpente vertical
  [
    Offset(0.0, 0.12),
    Offset(0.15, 0.12),
    Offset(0.15, 0.88),
    Offset(0.4, 0.88),
    Offset(0.4, 0.12),
    Offset(0.65, 0.12),
    Offset(0.65, 0.88),
    Offset(0.9, 0.88),
    Offset(0.9, 0.5),
    Offset(1.0, 0.5),
  ],
  // Mapa 3 (waves 9+): serpente horizontal
  [
    Offset(0.0, 0.1),
    Offset(0.8, 0.1),
    Offset(0.8, 0.35),
    Offset(0.15, 0.35),
    Offset(0.15, 0.6),
    Offset(0.8, 0.6),
    Offset(0.8, 0.85),
    Offset(1.0, 0.85),
  ],
];

// ==========================================
// DIFICULDADE
// ==========================================

enum Difficulty { easy, medium, hard }

class DifficultyInfo {
  final String name;
  final String desc;
  final Color color;
  final IconData icon;
  final int startReiatsu;
  final int lives;
  final double hpMult; // vida dos inimigos
  final double countMult; // quantidade de inimigos por wave
  final double towerDmgMult; // dano que os inimigos causam nas torres
  final double rewardMult; // reiatsu ganho (kills e bônus de wave)
  final double coinMult; // moedas Kan ganhas

  const DifficultyInfo({
    required this.name,
    required this.desc,
    required this.color,
    required this.icon,
    required this.startReiatsu,
    required this.lives,
    required this.hpMult,
    required this.countMult,
    required this.towerDmgMult,
    required this.rewardMult,
    required this.coinMult,
  });
}

const Map<Difficulty, DifficultyInfo> difficultyInfo = {
  Difficulty.easy: DifficultyInfo(
    name: 'FÁCIL',
    desc: 'Mais vidas e reiatsu. Inimigos mais fracos e menos numerosos. Moedas Kan pela metade.',
    color: Colors.greenAccent,
    icon: Icons.sentiment_satisfied_alt,
    startReiatsu: 400,
    lives: 30,
    hpMult: 0.8,
    countMult: 0.85,
    towerDmgMult: 0.6,
    rewardMult: 1.1,
    coinMult: 0.5,
  ),
  Difficulty.medium: DifficultyInfo(
    name: 'MÉDIO',
    desc: 'A experiência padrão de Soul Defense.',
    color: Colors.amberAccent,
    icon: Icons.local_fire_department,
    startReiatsu: 260,
    lives: 20,
    hpMult: 1.0,
    countMult: 1.0,
    towerDmgMult: 1.0,
    rewardMult: 1.0,
    coinMult: 1.0,
  ),
  Difficulty.hard: DifficultyInfo(
    name: 'DIFÍCIL',
    desc: 'Poucas vidas, inimigos duros e muito perigosos para as torres. Moedas Kan em dobro.',
    color: Colors.redAccent,
    icon: Icons.whatshot,
    startReiatsu: 200,
    lives: 12,
    hpMult: 1.3,
    countMult: 1.2,
    towerDmgMult: 1.5,
    rewardMult: 0.9,
    coinMult: 2.0,
  ),
};

// ==========================================
// PERFIL DO JOGADOR (moedas Kan + torres compradas)
// Fica na memória enquanto o app estiver aberto.
// Para salvar de verdade, use o pacote shared_preferences.
// ==========================================

class PlayerProfile extends ChangeNotifier {
  int coins = 0;
  final Set<TowerType> unlocked = {
    for (final e in towerInfo.entries)
      if (e.value.coinCost == 0) e.key,
  };

  bool has(TowerType t) => unlocked.contains(t);

  void addCoins(int n) {
    coins += n;
    notifyListeners();
  }

  bool buy(TowerType t) {
    final price = towerInfo[t]!.coinCost;
    if (has(t) || coins < price) return false;
    coins -= price;
    unlocked.add(t);
    notifyListeners();
    return true;
  }
}

final PlayerProfile profile = PlayerProfile();

// ==========================================
// GRID DE BLOCOS
// ==========================================

class GridInfo {
  final int cols;
  final int rows;
  final double cell;
  final double offsetY;
  final Set<int> pathCells;
  final List<Offset> waypoints;

  GridInfo._(this.cols, this.rows, this.cell, this.offsetY, this.pathCells, this.waypoints);

  factory GridInfo.build(Size size, List<Offset> normalized) {
    // Blocos pequenos (~36px) independentemente do tamanho da tela
    final cols = max(8, (size.width / kCellTarget).round());
    final cell = size.width / cols;
    final rows = max(6, (size.height / cell).floor());
    final offsetY = (size.height - rows * cell) / 2;

    final pts = normalized
        .map((p) => Point<int>((p.dx * (cols - 1)).round(), (p.dy * (rows - 1)).round()))
        .toList();

    final path = <int>{};
    for (int i = 0; i < pts.length; i++) {
      path.add(pts[i].y * cols + pts[i].x);
      if (i + 1 < pts.length) {
        final a = pts[i];
        final b = pts[i + 1];
        final dx = (b.x - a.x).sign;
        final dy = (b.y - a.y).sign;
        int x = a.x;
        int y = a.y;
        while (x != b.x || y != b.y) {
          if (x != b.x) {
            x += dx;
          } else {
            y += dy;
          }
          path.add(y * cols + x);
        }
      }
    }

    Offset center(Point<int> p) => Offset((p.x + 0.5) * cell, offsetY + (p.y + 0.5) * cell);
    return GridInfo._(cols, rows, cell, offsetY, path, pts.map(center).toList());
  }

  Offset center(int c, int r) => Offset((c + 0.5) * cell, offsetY + (r + 0.5) * cell);

  Rect cellRect(int c, int r) => Rect.fromLTWH(c * cell, offsetY + r * cell, cell, cell);

  Point<int>? cellAt(Offset p) {
    final c = (p.dx / cell).floor();
    final r = ((p.dy - offsetY) / cell).floor();
    if (c < 0 || r < 0 || c >= cols || r >= rows) return null;
    return Point<int>(c, r);
  }

  bool isPath(int c, int r) => pathCells.contains(r * cols + c);
}

// ==========================================
// MODELOS DO JOGO
// ==========================================

enum TowerType {
  ichigo,
  rukia,
  byakuya,
  komamura,
  soiFon,
  renji,
  hitsugaya,
  mayuri,
  kira,
  ikkaku,
  shinji,
}

enum EnemyType { hollow, menosGrande, adjuchas, fishbone, arrancar, szayel, aaroniero, grimmjow }

// Bosses: wave 5 (Aaroniero), 10 (Szayelaporro), 15 (Grimmjow), 20 (Szayelaporro),
// 25 (Aaroniero), 30 (Szayelaporro), 35 (Aaroniero), 40 (Szayelaporro), 45 (Grimmjow)...
EnemyType? bossForWave(int wave) {
  if (wave % 30 == 15) return EnemyType.grimmjow;
  if (wave % 10 == 5) return EnemyType.aaroniero;
  if (wave % 10 == 0) return EnemyType.szayel;
  return null;
}

int bossCoins(EnemyType t) {
  if (t == EnemyType.aaroniero) return 8;
  if (t == EnemyType.grimmjow) return 20;
  return 15;
}

String bossName(EnemyType t) {
  if (t == EnemyType.aaroniero) return 'Aaroniero Arruruerie';
  if (t == EnemyType.grimmjow) return 'Grimmjow Jaegerjaquez';
  return 'Szayelaporro Granz';
}

Color bossColor(EnemyType t) {
  if (t == EnemyType.aaroniero) return Colors.tealAccent;
  if (t == EnemyType.grimmjow) return Colors.lightBlueAccent;
  return Colors.pinkAccent;
}

/// Dados de balanceamento de cada torre (tudo num lugar só).
class TowerInfo {
  final String name;
  final String shortName;
  final String superName;
  final String desc;
  final String rank;
  final String blurb;
  final Color color;
  final int cost; // custo em Reiatsu (na batalha)
  final int coinCost; // custo em moedas Kan na loja (0 = já vem liberada)
  final double range;
  final double fireRate;
  final double damage;
  final double superCooldown;
  final double superRangeMult;

  const TowerInfo({
    required this.name,
    required this.shortName,
    required this.superName,
    required this.desc,
    required this.rank,
    required this.blurb,
    required this.color,
    required this.cost,
    required this.range,
    required this.fireRate,
    required this.damage,
    required this.superCooldown,
    required this.superRangeMult,
    this.coinCost = 0,
  });
}

const Map<TowerType, TowerInfo> towerInfo = {
  TowerType.ichigo: TowerInfo(
    name: 'Ichigo Kurosaki',
    shortName: 'Ichigo',
    superName: 'Getsuga Supremo',
    desc: 'Dano Rápido',
    rank: 'Substituto',
    blurb: 'Atirador rápido. O super dispara um Getsuga e acelera os tiros.',
    color: Colors.orangeAccent,
    cost: 140,
    range: 120,
    fireRate: 0.66,
    damage: 20,
    superCooldown: 15,
    superRangeMult: 1.4,
  ),
  TowerType.rukia: TowerInfo(
    name: 'Rukia Kuchiki',
    shortName: 'Rukia',
    superName: 'Hakka no Togame',
    desc: 'Lentidão (Gelo)',
    rank: 'Shinigami',
    blurb: 'Seus tiros deixam os inimigos lentos. O super congela todos no alcance.',
    color: Colors.cyanAccent,
    cost: 120,
    range: 115,
    fireRate: 0.88,
    damage: 12,
    superCooldown: 12,
    superRangeMult: 1.5,
  ),
  TowerType.byakuya: TowerInfo(
    name: 'Byakuya Kuchiki',
    shortName: 'Byakuya',
    superName: 'Senkei Kageyoshi',
    desc: 'Multi-Alvo',
    rank: 'Capitão',
    blurb: 'Ataca vários inimigos de uma vez. O super corta todos no alcance.',
    color: Colors.pinkAccent,
    cost: 180,
    range: 155,
    fireRate: 1.05,
    damage: 19,
    superCooldown: 12,
    superRangeMult: 1.5,
  ),
  // Dano em área, lento. Alcance/explosão aumentados para facilitar acertar.
  TowerType.komamura: TowerInfo(
    name: 'Sajin Komamura',
    shortName: 'Komamura',
    superName: 'Kokujo Tengen Myoo',
    desc: 'Dano em Área',
    rank: 'Capitão',
    blurb: 'Tiros explosivos que acertam grupos. O super esmaga o maior aglomerado.',
    color: Colors.lightGreenAccent,
    cost: 220,
    range: 112,
    fireRate: 1.5,
    damage: 30,
    superCooldown: 14,
    superRangeMult: 1.6,
  ),
  // Assassina: mira no inimigo mais forte; a cada 2º golpe no mesmo alvo causa 3x de dano.
  TowerType.soiFon: TowerInfo(
    name: 'Soi Fon',
    shortName: 'Soi Fon',
    superName: 'Nigeki Kessatsu',
    desc: 'Marca da Morte',
    rank: 'Capitã',
    blurb: 'Mira no inimigo mais forte. Golpes seguidos no mesmo alvo causam dano triplo.',
    color: Colors.yellowAccent,
    cost: 160,
    coinCost: 20,
    range: 135,
    fireRate: 0.62,
    damage: 9,
    superCooldown: 14,
    superRangeMult: 1.5,
  ),
  // Tenente: mais barato e mais fraco que os capitães.
  TowerType.renji: TowerInfo(
    name: 'Renji Abarai',
    shortName: 'Renji',
    superName: 'Hikotsu Taiho',
    desc: 'Golpe Encadeado',
    rank: 'Tenente',
    blurb: 'Barato e eficiente. Cada golpe salta para o inimigo mais próximo. O super dispara um raio em linha.',
    color: Colors.redAccent,
    cost: 110,
    coinCost: 12,
    range: 100,
    fireRate: 0.7,
    damage: 14,
    superCooldown: 13,
    superRangeMult: 1.5,
  ),
  TowerType.hitsugaya: TowerInfo(
    name: 'Toshiro Hitsugaya',
    shortName: 'Hitsugaya',
    superName: 'Sennen Hyoro',
    desc: 'Gelo e Controle',
    rank: 'Capitão',
    blurb: 'Tiros congelam por chance e deixam lento. O super cria um campo de gelo que fere e prende.',
    color: Colors.blueAccent,
    cost: 200,
    coinCost: 25,
    range: 130,
    fireRate: 0.9,
    damage: 22,
    superCooldown: 14,
    superRangeMult: 1.5,
  ),
  TowerType.mayuri: TowerInfo(
    name: 'Mayuri Kurotsuchi',
    shortName: 'Mayuri',
    superName: 'Konjiki Ashisogi Jizo',
    desc: 'Veneno (DoT)',
    rank: 'Capitão',
    blurb: 'Envenena 2 alvos por vez. O super infecta todos no alcance com veneno pesado.',
    color: Colors.purpleAccent,
    cost: 210,
    coinCost: 30,
    range: 125,
    fireRate: 0.9,
    damage: 11,
    superCooldown: 14,
    superRangeMult: 1.5,
  ),
  // Tenente: lentidão cumulativa (Wabisuke dobra o peso a cada golpe).
  TowerType.kira: TowerInfo(
    name: 'Izuru Kira',
    shortName: 'Kira',
    superName: 'Wabisuke: Peso Dobrado',
    desc: 'Peso (Lentidão)',
    rank: 'Tenente',
    blurb: 'Cada golpe do Wabisuke dobra o peso do inimigo: a lentidão se acumula. O super joga o peso máximo em todos no alcance.',
    color: Color(0xFFB39DDB),
    cost: 120,
    coinCost: 14,
    range: 118,
    fireRate: 0.95,
    damage: 10,
    superCooldown: 13,
    superRangeMult: 1.5,
  ),
  // Corpo a corpo: alcance curto, dano alto, golpe em arco.
  TowerType.ikkaku: TowerInfo(
    name: 'Ikkaku Madarame',
    shortName: 'Ikkaku',
    superName: 'Ryumon Hozukimaru',
    desc: 'Lança Brutal',
    rank: '3º Assento',
    blurb: 'Alcance curto, dano altíssimo e golpe em arco que acerta vizinhos. O super parte o inimigo mais forte e quem estiver perto.',
    color: Color(0xFFFF7043),
    cost: 150,
    coinCost: 18,
    range: 85,
    fireRate: 0.8,
    damage: 34,
    superCooldown: 14,
    superRangeMult: 1.5,
  ),
  // Controle: Sakanade inverte os sentidos e faz os inimigos andarem para trás.
  TowerType.shinji: TowerInfo(
    name: 'Shinji Hirako',
    shortName: 'Shinji',
    superName: 'Sakanade Sakasama no Sekai',
    desc: 'Inversão (Confusão)',
    rank: 'Capitão',
    blurb: 'Seus golpes podem inverter os sentidos e fazer o inimigo voltar pelo caminho. O super inverte todos no alcance.',
    color: Color(0xFFFFE082),
    cost: 230,
    coinCost: 35,
    range: 128,
    fireRate: 1.0,
    damage: 18,
    superCooldown: 15,
    superRangeMult: 1.5,
  ),
};

class Tower {
  final String id;
  final TowerType type;
  int col;
  int row;
  Offset position;
  int level = 1; // 1 = Selado, 2 = Shikai, 3 = Bankai
  double cooldownTimer = 0.0;

  // Total de reiatsu gasto (compra + upgrades), usado no reembolso ao vender
  int invested;

  // Vida e atordoamento (inimigos podem atacar torres)
  double hp = kTowerBaseHp;
  double stunTimer = 0.0;

  // Super / Ability
  double superTimer = 6.0;
  double superBuffTimer = 0.0;

  Tower({
    required this.id,
    required this.type,
    required this.col,
    required this.row,
    required this.position,
    required this.invested,
  });

  TowerInfo get info => towerInfo[type]!;
  String get name => info.name;
  String get superName => info.superName;
  Color get color => info.color;
  double get superCooldown => info.superCooldown;

  String get formName {
    if (level == 1) return 'Selado';
    if (level == 2) return 'Shikai';
    return 'Bankai';
  }

  bool get isSuperReady => superTimer >= superCooldown;

  bool get isStunned => stunTimer > 0;

  double get maxHp => kTowerBaseHp + (level - 1) * kTowerHpPerLevel;

  double get superProgress => (superTimer / superCooldown).clamp(0.0, 1.0);

  double get range => info.range + (level - 1) * 25;

  double get superRange => range * info.superRangeMult;

  double get fireRate {
    double rate = max(0.14, info.fireRate - (level - 1) * 0.14);
    if (superBuffTimer > 0) rate *= 0.6;
    return rate;
  }

  double get damage => info.damage * pow(1.6, level - 1);

  // Raio da explosão dos tiros do Komamura / golpe em arco do Ikkaku
  double get splashRadius {
    if (type == TowerType.komamura) return 55.0 + (level - 1) * 10;
    if (type == TowerType.ikkaku) return 30.0 + (level - 1) * 6;
    return 0.0;
  }

  int get upgradeCost => level * 150;

  int get sellValue => (invested * 0.6).floor();
}

class Enemy {
  final EnemyType type;
  double hp;
  final double maxHp;
  final double baseSpeed;
  final int reward;
  final int damageToBase;
  final double radius;
  final Color color;

  Offset position;
  int waypointIndex = 0;
  double slowTimer = 0.0;
  double freezeTimer = 0.0;
  double markTimer = 0.0; // "Marca da Morte" da Soi Fon
  double poisonTimer = 0.0; // veneno do Mayuri
  double poisonDps = 0.0;
  double hasteTimer = 0.0; // Glotonería do Aaroniero / investida do Grimmjow
  double abilityTimer = 4.0; // habilidade do boss
  int weightStacks = 0; // peso do Wabisuke (Kira)
  double weightTimer = 0.0;
  double confuseTimer = 0.0; // Sakanade (Shinji): anda para trás

  // Ataque contra torres (0 = não ataca torres)
  final double attackRange;
  final double attackCooldown;
  final double towerDamage;
  final double stunSeconds;
  double attackTimer = 2.0;

  Enemy({
    required this.type,
    required this.hp,
    required this.baseSpeed,
    required this.reward,
    required this.damageToBase,
    required this.radius,
    required this.color,
    required this.position,
    this.attackRange = 0.0,
    this.attackCooldown = 3.0,
    this.towerDamage = 0.0,
    this.stunSeconds = 0.0,
  }) : maxHp = hp;

  bool get isBoss =>
      type == EnemyType.szayel || type == EnemyType.aaroniero || type == EnemyType.grimmjow;

  bool get isFrozen => freezeTimer > 0;

  bool get isConfused => confuseTimer > 0;

  // Boss resiste a congelamento
  void applyFreeze(double seconds) {
    freezeTimer = max(freezeTimer, isBoss ? seconds * 0.25 : seconds);
  }

  // Boss resiste à confusão
  void applyConfuse(double seconds) {
    confuseTimer = max(confuseTimer, isBoss ? seconds * 0.3 : seconds);
  }

  // Peso do Wabisuke: boss acumula menos
  void addWeight(int n, {double seconds = 4.0}) {
    weightStacks = min(isBoss ? 3 : 6, weightStacks + n);
    weightTimer = max(weightTimer, seconds);
  }

  double get currentSpeed {
    if (isFrozen) return 0.0;
    double s = baseSpeed;
    if (slowTimer > 0) s *= isBoss ? 0.7 : 0.45;
    if (weightStacks > 0) s /= (1 + 0.2 * weightStacks);
    if (hasteTimer > 0) s *= 1.5;
    return s;
  }
}

class Projectile {
  Offset position;
  final Enemy target;
  final double speed;
  final double damage;
  final Color color;
  final double radius;
  final double slowSeconds;
  final bool appliesMark;
  final bool isSuper;
  final double splashRadius;
  final double poisonDps;
  final double freezeChance;
  final double chainFactor;
  final int weight;
  final double confuseChance;
  final double confuseSeconds;

  Projectile({
    required this.position,
    required this.target,
    required this.speed,
    required this.damage,
    required this.color,
    this.radius = 5.5,
    this.slowSeconds = 0.0,
    this.appliesMark = false,
    this.isSuper = false,
    this.splashRadius = 0.0,
    this.poisonDps = 0.0,
    this.freezeChance = 0.0,
    this.chainFactor = 0.0,
    this.weight = 0,
    this.confuseChance = 0.0,
    this.confuseSeconds = 0.0,
  });
}

class SlashEffect {
  final Offset position;
  final Color color;
  final double maxRadius;
  double age = 0.0;
  final double duration = 0.35;

  SlashEffect({
    required this.position,
    required this.color,
    required this.maxRadius,
  });

  double get progress => (age / duration).clamp(0.0, 1.0);
  bool get isDone => age >= duration;
}

// Raio/ataque de um inimigo contra uma torre
class BeamEffect {
  final Offset from;
  final Offset to;
  final Color color;
  double age = 0.0;
  final double duration = 0.25;

  BeamEffect({required this.from, required this.to, required this.color});

  double get progress => (age / duration).clamp(0.0, 1.0);
  bool get isDone => age >= duration;
}

// Área persistente (campo de gelo do Hitsugaya)
class Zone {
  final Offset position;
  final double radius;
  final double duration;
  final double dps;
  final Color color;
  double timeLeft;

  Zone({
    required this.position,
    required this.radius,
    required this.duration,
    required this.dps,
    required this.color,
  }) : timeLeft = duration;
}

// ==========================================
// COMPONENTES DE UI COMPARTILHADOS
// ==========================================

class CoinChip extends StatelessWidget {
  const CoinChip({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: profile,
      builder: (context, _) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xCC1A1D2B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.toll, size: 16, color: Colors.amberAccent),
            const SizedBox(width: 4),
            Text(
              '${profile.coins}',
              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.amberAccent),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// MENU PRINCIPAL
// ==========================================

class MenuScreen extends StatelessWidget {
  const MenuScreen({super.key});

  Widget _menuButton(String label, IconData icon, Color color, VoidCallback onTap) {
    return SizedBox(
      width: 270,
      height: 52,
      child: ElevatedButton.icon(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1D2136), Color(0xFF0B0C13)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Align(alignment: Alignment.centerRight, child: CoinChip()),
                  const SizedBox(height: 24),
                  const Text(
                    'BLEACH',
                    style: TextStyle(
                      fontSize: 46,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 8,
                      color: Colors.orangeAccent,
                    ),
                  ),
                  const Text(
                    'SOUL DEFENSE',
                    style: TextStyle(fontSize: 18, letterSpacing: 6, color: Colors.white70),
                  ),
                  const SizedBox(height: 28),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final t in [
                        TowerType.ichigo,
                        TowerType.rukia,
                        TowerType.byakuya,
                        TowerType.komamura,
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: SizedBox(
                            width: 58,
                            height: 58,
                            child: CustomPaint(painter: CharacterSpritePainter(type: t, level: 3)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 32),
                  _menuButton('JOGAR', Icons.play_arrow, Colors.orangeAccent, () {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DifficultyScreen()));
                  }),
                  const SizedBox(height: 14),
                  _menuButton('LOJA DO URAHARA', Icons.storefront, Colors.amberAccent, () {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UraharaShopScreen()));
                  }),
                  const SizedBox(height: 24),
                  const Text(
                    'Ganhe moedas Kan completando waves e derrotando bosses.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================
// SELEÇÃO DE DIFICULDADE
// ==========================================

class DifficultyScreen extends StatelessWidget {
  const DifficultyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1D2B),
        title: const Text('Escolha a Dificuldade', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: const [
          Center(child: CoinChip()),
          SizedBox(width: 14),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final d in Difficulty.values) ...[
            _buildCard(context, d, difficultyInfo[d]!),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }

  Widget _buildCard(BuildContext context, Difficulty d, DifficultyInfo info) {
    String coinText(double m) => m == 1.0 ? 'normais' : '×${m.toString()}';

    return GestureDetector(
      onTap: () {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => GameScreen(difficulty: d)),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1D2B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: info.color.withOpacity(0.8), width: 2),
        ),
        child: Row(
          children: [
            Icon(info.icon, size: 42, color: info.color),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    info.name,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: info.color, letterSpacing: 2),
                  ),
                  const SizedBox(height: 4),
                  Text(info.desc, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  const SizedBox(height: 8),
                  Text(
                    'Vidas: ${info.lives}  •  Reiatsu inicial: ${info.startReiatsu} ⚡\n'
                    'Vida dos inimigos: ×${info.hpMult}  •  Dano nas torres: ×${info.towerDmgMult}\n'
                    'Moedas Kan: ${coinText(info.coinMult)}',
                    style: const TextStyle(fontSize: 11, color: Colors.white54, height: 1.4),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: info.color),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// LOJA DO URAHARA
// ==========================================

class UraharaShopScreen extends StatelessWidget {
  const UraharaShopScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final items = towerInfo.entries.where((e) => e.value.coinCost > 0).toList()
      ..sort((a, b) => a.value.coinCost.compareTo(b.value.coinCost));

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1D2B),
        title: const Text('Loja do Urahara', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: const [
          Center(child: CoinChip()),
          SizedBox(width: 14),
        ],
      ),
      body: AnimatedBuilder(
        animation: profile,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF1F2336),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
                ),
                child: const Text(
                  'Ora ora~ Bem-vindo à Urahara Shoten! 🎩\n'
                  'Troque suas moedas Kan por novos aliados. Torres compradas ficam disponíveis '
                  'na loja de batalha. Tenentes custam menos que capitães.',
                  style: TextStyle(fontSize: 13, height: 1.35),
                ),
              ),
              const SizedBox(height: 14),
              for (final entry in items) ...[
                _buildItem(context, entry.key, entry.value),
                const SizedBox(height: 12),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildItem(BuildContext context, TowerType type, TowerInfo info) {
    final owned = profile.has(type);
    final canAfford = profile.coins >= info.coinCost;
    final isLieutenant = info.rank == 'Tenente';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1D2B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: info.color.withOpacity(owned ? 0.9 : 0.4), width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 60,
            height: 60,
            child: CustomPaint(painter: CharacterSpritePainter(type: type, level: 2)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        info.name,
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: info.color),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: (isLieutenant ? Colors.greenAccent : Colors.amberAccent).withOpacity(0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        info.rank,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: isLieutenant ? Colors.greenAccent : Colors.amberAccent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(info.blurb, style: const TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 6),
                Text(
                  'Batalha: ${info.cost} ⚡  •  Dano ${info.damage.toInt()}  •  Alcance ${info.range.toInt()}\n'
                  'Super: ${info.superName}',
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 88,
            child: owned
                ? const Column(
                    children: [
                      Icon(Icons.check_circle, color: Colors.greenAccent),
                      SizedBox(height: 2),
                      Text('Comprado', style: TextStyle(fontSize: 11, color: Colors.greenAccent)),
                    ],
                  )
                : ElevatedButton(
                    onPressed: canAfford
                        ? () {
                            profile.buy(type);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('${info.shortName} desbloqueado!')),
                            );
                          }
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amberAccent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Comprar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.toll, size: 13),
                            const SizedBox(width: 3),
                            Text('${info.coinCost}', style: const TextStyle(fontWeight: FontWeight.bold)),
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

// ==========================================
// TELA DO JOGO E MOTOR
// ==========================================

class GameScreen extends StatefulWidget {
  final Difficulty difficulty;

  const GameScreen({super.key, this.difficulty = Difficulty.medium});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with SingleTickerProviderStateMixin {
  late Ticker _ticker;
  Duration _lastElapsed = Duration.zero;
  final Random _rng = Random();

  DifficultyInfo get diff => difficultyInfo[widget.difficulty]!;

  // Estado do Jogador
  int reiatsu = 0;
  int soulSocietyLives = 0;
  int wave = 0;
  int runCoins = 0; // moedas Kan ganhas nesta partida
  bool isWaveActive = false;
  bool isGameOver = false;

  // Poder especial da Orihime
  double orihimeCd = 0.0;

  // Controle de tempo
  bool isPaused = false;
  int gameSpeed = 1; // 1x ou 2x
  double nextWaveTimer = -1; // contagem para a próxima wave (-1 = manual)

  // Mapa / Grid
  int mapIndex = 0;
  GridInfo? _grid;
  int _lastEvicted = 0;
  int _lastRefund = 0;

  // Entidades
  final List<Tower> towers = [];
  final List<Enemy> enemies = [];
  final List<Projectile> projectiles = [];
  final List<SlashEffect> effects = [];
  final List<BeamEffect> beams = [];
  final List<Zone> zones = [];

  // Controle de Wave
  final List<EnemyType> _spawnQueue = [];
  double _spawnTimer = 0.0;

  // UI & Seleção
  TowerType? selectedShopTower;
  Tower? selectedPlacedTower;
  Tower? movingTower;
  String? bannerMessage;
  double bannerTimer = 0.0;

  Size _arenaSize = Size.zero;

  @override
  void initState() {
    super.initState();
    reiatsu = diff.startReiatsu;
    soulSocietyLives = diff.lives;
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _showBanner(String text, {double seconds = 1.6}) {
    bannerMessage = text;
    bannerTimer = seconds;
  }

  // Quantidade de inimigos ajustada pela dificuldade
  int _n(num base) => max(1, (base * diff.countMult).round());

  // Moedas Kan ajustadas pela dificuldade
  int _coins(int base) => max(1, (base * diff.coinMult).round());

  double get _hpMult => (1.0 + (wave - 1) * 0.25) * diff.hpMult;

  // ==========================================
  // GRID
  // ==========================================
  void _rebuildGrid() {
    _grid = GridInfo.build(_arenaSize, kMaps[mapIndex]);
    _syncTowersToGrid();
  }

  /// Reposiciona as torres no grid atual. Torres que ficaram em cima do caminho
  /// (após troca de mapa) são vendidas com reembolso de 100%.
  void _syncTowersToGrid() {
    final g = _grid!;
    _lastEvicted = 0;
    _lastRefund = 0;
    for (int i = towers.length - 1; i >= 0; i--) {
      final t = towers[i];
      t.col = min(max(t.col, 0), g.cols - 1);
      t.row = min(max(t.row, 0), g.rows - 1);
      if (g.isPath(t.col, t.row)) {
        _lastRefund += t.invested;
        _lastEvicted++;
        if (selectedPlacedTower == t) selectedPlacedTower = null;
        if (movingTower == t) movingTower = null;
        towers.removeAt(i);
      } else {
        t.position = g.center(t.col, t.row);
      }
    }
    reiatsu += _lastRefund;
  }

  Tower? _towerAtCell(Point<int> p) {
    for (final t in towers) {
      if (t.col == p.x && t.row == p.y) return t;
    }
    return null;
  }

  bool _isCellFree(Point<int> p, {Tower? ignore}) {
    if (_grid!.isPath(p.x, p.y)) return false;
    for (final t in towers) {
      if (t == ignore) continue;
      if (t.col == p.x && t.row == p.y) return false;
    }
    return true;
  }

  double _distToSegment(Offset p, Offset a, Offset b) {
    final l2 = (a - b).distanceSquared;
    if (l2 == 0) return (p - a).distance;
    double t = ((p.dx - a.dx) * (b.dx - a.dx) + (p.dy - a.dy) * (b.dy - a.dy)) / l2;
    t = t.clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * (b.dx - a.dx), a.dy + t * (b.dy - a.dy));
    return (p - proj).distance;
  }

  // ==========================================
  // GAME LOOP (60 FPS)
  // ==========================================
  void _onTick(Duration elapsed) {
    if (_lastElapsed == Duration.zero) {
      _lastElapsed = elapsed;
      return;
    }
    final double dt = ((elapsed - _lastElapsed).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastElapsed = elapsed;

    if (isGameOver || isPaused || _grid == null) return;

    setState(() {
      if (bannerTimer > 0) {
        bannerTimer -= dt;
        if (bannerTimer <= 0) bannerMessage = null;
      }

      for (int step = 0; step < gameSpeed; step++) {
        if (orihimeCd > 0) orihimeCd = max(0.0, orihimeCd - dt);
        _updateWaveSpawner(dt);
        _updateEnemies(dt);
        _updateTowers(dt);
        _updateProjectiles(dt);
        _updateZones(dt);
        _updateEffects(dt);
      }
    });
  }

  void _startNextWave() {
    if (isWaveActive || isGameOver) return;
    setState(_beginWave);
  }

  void _beginWave() {
    nextWaveTimer = -1;
    wave++;
    isWaveActive = true;
    _spawnTimer = 0.0;
    _spawnQueue.clear();

    final hollowCount = _n(5 + wave * 3);
    for (int i = 0; i < hollowCount; i++) {
      _spawnQueue.add(EnemyType.hollow);
    }
    if (wave >= 2) {
      for (int i = 0; i < _n(wave); i++) {
        _spawnQueue.add(EnemyType.adjuchas);
      }
    }
    if (wave >= 3) {
      final menosCount = _n((wave / 2).floor());
      for (int i = 0; i < menosCount; i++) {
        _spawnQueue.add(EnemyType.menosGrande);
      }
      // Fishbone: atordoa torres
      final fishCount = _n((wave / 3).ceil());
      for (int i = 0; i < fishCount; i++) {
        _spawnQueue.add(EnemyType.fishbone);
      }
    }
    if (wave >= 4) {
      // Arrancar: dispara Cero nas torres
      final arrancarCount = _n((wave / 4).floor());
      for (int i = 0; i < arrancarCount; i++) {
        _spawnQueue.add(EnemyType.arrancar);
      }
    }
    _spawnQueue.shuffle();

    final boss = bossForWave(wave);
    if (boss != null) {
      _spawnQueue.add(boss); // o boss é o último a entrar
      _showBanner('WAVE $wave — BOSS: ${bossName(boss).toUpperCase()}!', seconds: 3.0);
    } else {
      _showBanner('WAVE $wave — HOLLOWS SE APROXIMAM!');
    }
  }

  void _updateWaveSpawner(double dt) {
    if (!isWaveActive) {
      if (nextWaveTimer > 0) {
        nextWaveTimer -= dt;
        if (nextWaveTimer <= 0) _beginWave();
      }
      return;
    }

    if (_spawnQueue.isNotEmpty) {
      _spawnTimer -= dt;
      if (_spawnTimer <= 0) {
        _spawnEnemy(_spawnQueue.removeAt(0));
        _spawnTimer = max(0.35, 1.1 - wave * 0.05);
      }
    } else if (enemies.isEmpty) {
      isWaveActive = false;
      final bonus = ((100 + (wave * 20)) * diff.rewardMult).round();
      final coins = _coins(kCoinsPerWave);
      reiatsu += bonus;
      profile.addCoins(coins);
      runCoins += coins;
      String msg = 'WAVE $wave CONCLUÍDA! +$bonus ⚡  +$coins 🪙';
      double secs = 2.5;

      if (wave % kMapChangeEvery == 0 && mapIndex < kMaps.length - 1) {
        mapIndex++;
        _rebuildGrid();
        msg += '\nO MAPA MUDOU! Novo caminho da Soul Society.';
        if (_lastEvicted > 0) {
          msg += '\n$_lastEvicted torre(s) no caminho foram reembolsadas (+$_lastRefund ⚡)';
        }
        secs = 4.5;
      }

      nextWaveTimer = kWaveBreakSeconds;
      _showBanner(msg, seconds: secs);
    }
  }

  void _spawnEnemy(EnemyType type) {
    final startPos = _grid!.waypoints.first;
    final hpMultiplier = _hpMult;

    switch (type) {
      case EnemyType.hollow:
        enemies.add(Enemy(
          type: type,
          hp: 55 * hpMultiplier,
          baseSpeed: 75,
          reward: 15,
          damageToBase: 1,
          radius: 15,
          color: const Color(0xFFF3F4F8),
          position: startPos,
        ));
        break;
      case EnemyType.adjuchas:
        enemies.add(Enemy(
          type: type,
          hp: 45 * hpMultiplier,
          baseSpeed: 135,
          reward: 22,
          damageToBase: 2,
          radius: 14,
          color: const Color(0xFFE53935),
          position: startPos,
        ));
        break;
      case EnemyType.menosGrande:
        enemies.add(Enemy(
          type: type,
          hp: 280 * hpMultiplier,
          baseSpeed: 38,
          reward: 55,
          damageToBase: 5,
          radius: 24,
          color: const Color(0xFF1E1B2E),
          position: startPos,
        ));
        break;
      case EnemyType.fishbone:
        // Atordoa a torre mais próxima
        enemies.add(Enemy(
          type: type,
          hp: 70 * hpMultiplier,
          baseSpeed: 80,
          reward: 28,
          damageToBase: 1,
          radius: 16,
          color: const Color(0xFF7E57C2),
          position: startPos,
          attackRange: 105,
          attackCooldown: 5.0,
          towerDamage: 6,
          stunSeconds: 2.5,
        ));
        break;
      case EnemyType.arrancar:
        // Dispara Cero na torre mais próxima
        enemies.add(Enemy(
          type: type,
          hp: 120 * hpMultiplier,
          baseSpeed: 70,
          reward: 40,
          damageToBase: 3,
          radius: 17,
          color: const Color(0xFFB0BEC5),
          position: startPos,
          attackRange: 135,
          attackCooldown: 3.5,
          towerDamage: 20,
        ));
        break;
      case EnemyType.aaroniero:
        enemies.add(Enemy(
          type: type,
          hp: 650 * hpMultiplier,
          baseSpeed: 30,
          reward: 250,
          damageToBase: 10,
          radius: 25,
          color: const Color(0xFF78909C),
          position: startPos,
        )..abilityTimer = 6.0);
        break;
      case EnemyType.szayel:
        enemies.add(Enemy(
          type: type,
          hp: 1200 * hpMultiplier,
          baseSpeed: 34,
          reward: 400,
          damageToBase: 15,
          radius: 26,
          color: const Color(0xFFF8BBD0),
          position: startPos,
        ));
        break;
      case EnemyType.grimmjow:
        enemies.add(Enemy(
          type: type,
          hp: 1500 * hpMultiplier,
          baseSpeed: 48,
          reward: 500,
          damageToBase: 20,
          radius: 26,
          color: const Color(0xFFE1F5FE),
          position: startPos,
        )..abilityTimer = 4.0);
        break;
    }
  }

  // Szayelaporro: Fornicarás (cria clones)
  void _summonClones(Enemy boss) {
    final hpMultiplier = _hpMult;
    for (int k = 0; k < 2; k++) {
      final clone = Enemy(
        type: EnemyType.hollow,
        hp: 40 * hpMultiplier,
        baseSpeed: 90,
        reward: 5,
        damageToBase: 1,
        radius: 11,
        color: const Color(0xFFF8BBD0),
        position: boss.position + Offset(k == 0 ? -12 : 12, 0),
      );
      clone.waypointIndex = boss.waypointIndex;
      enemies.add(clone);
    }
    effects.add(SlashEffect(position: boss.position, color: Colors.pinkAccent, maxRadius: 60));
    _showBanner('SZAYELAPORRO: FORNICARÁS!');
  }

  // Aaroniero: Glotonería (absorve almas: cura e acelera)
  void _glotoneria(Enemy boss) {
    boss.hp = min(boss.maxHp, boss.hp + boss.maxHp * 0.06);
    boss.hasteTimer = 2.5;
    effects.add(SlashEffect(position: boss.position, color: Colors.tealAccent, maxRadius: 55));
    _showBanner('AARONIERO: GLOTONERÍA!');
  }

  // Grimmjow: Desgarrón (garras que ferem e atordoam até 3 torres próximas)
  // Retorna true se acertou alguma torre.
  bool _grimmjowAttack(Enemy boss) {
    const reach = 170.0;
    final near = towers.where((t) => (t.position - boss.position).distance <= reach).toList()
      ..sort((a, b) => (a.position - boss.position).distance.compareTo((b.position - boss.position).distance));
    if (near.isEmpty) return false;

    boss.hasteTimer = 1.5; // investida de pantera
    effects.add(SlashEffect(position: boss.position, color: Colors.lightBlueAccent, maxRadius: 70));
    for (final t in near.take(3)) {
      beams.add(BeamEffect(from: boss.position, to: t.position, color: Colors.lightBlueAccent));
      _hitTower(t, 45 * diff.towerDmgMult, stun: 1.5, color: Colors.lightBlueAccent);
    }
    _showBanner('GRIMMJOW: DESGARRÓN!');
    return true;
  }

  // Dano em uma torre (pode destruí-la)
  void _hitTower(Tower t, double dmg, {double stun = 0.0, Color color = Colors.redAccent}) {
    t.hp -= dmg;
    if (stun > 0) t.stunTimer = max(t.stunTimer, stun);
    effects.add(SlashEffect(position: t.position, color: color, maxRadius: 28));
    if (t.hp <= 0) {
      towers.remove(t);
      if (selectedPlacedTower == t) selectedPlacedTower = null;
      if (movingTower == t) movingTower = null;
      _showBanner('${t.info.shortName} foi derrotado!');
    }
  }

  // Ataque comum de inimigos contra torres (Fishbone / Arrancar)
  void _enemyAttackTowers(Enemy enemy, double dt) {
    if (enemy.attackRange <= 0 || enemy.isFrozen) return;
    enemy.attackTimer -= dt;
    if (enemy.attackTimer > 0) return;

    Tower? target;
    double best = enemy.attackRange;
    for (final t in towers) {
      final d = (t.position - enemy.position).distance;
      if (d <= best) {
        best = d;
        target = t;
      }
    }
    if (target == null) {
      enemy.attackTimer = 0.0; // ataca assim que uma torre entrar no alcance
      return;
    }

    final color = enemy.stunSeconds > 0 ? Colors.purpleAccent : Colors.redAccent;
    beams.add(BeamEffect(from: enemy.position, to: target.position, color: color));
    _hitTower(target, enemy.towerDamage * diff.towerDmgMult, stun: enemy.stunSeconds, color: color);
    enemy.attackTimer = enemy.attackCooldown;
  }

  void _updateEnemies(double dt) {
    final waypoints = _grid!.waypoints;
    for (int i = enemies.length - 1; i >= 0; i--) {
      final enemy = enemies[i];

      if (enemy.freezeTimer > 0) enemy.freezeTimer -= dt;
      if (enemy.slowTimer > 0) enemy.slowTimer -= dt;
      if (enemy.markTimer > 0) enemy.markTimer -= dt;
      if (enemy.hasteTimer > 0) enemy.hasteTimer -= dt;
      if (enemy.confuseTimer > 0) enemy.confuseTimer -= dt;
      if (enemy.weightTimer > 0) {
        enemy.weightTimer -= dt;
        if (enemy.weightTimer <= 0) enemy.weightStacks = 0;
      }

      // Veneno (dano por segundo)
      if (enemy.poisonTimer > 0) {
        enemy.poisonTimer -= dt;
        _damageEnemy(enemy, enemy.poisonDps * dt);
        if (enemy.hp <= 0) continue; // morreu pelo veneno
        if (enemy.poisonTimer <= 0) enemy.poisonDps = 0;
      }

      if (enemy.isBoss) {
        enemy.abilityTimer -= dt;
        if (enemy.abilityTimer <= 0) {
          if (enemy.type == EnemyType.szayel) {
            enemy.abilityTimer = 6.5;
            _summonClones(enemy);
          } else if (enemy.type == EnemyType.grimmjow) {
            // Se não há torre por perto, tenta de novo logo
            enemy.abilityTimer = _grimmjowAttack(enemy) ? 5.0 : 0.8;
          } else {
            enemy.abilityTimer = 8.0;
            _glotoneria(enemy);
          }
        }
      }

      _enemyAttackTowers(enemy, dt);

      if (enemy.waypointIndex + 1 >= waypoints.length) {
        soulSocietyLives -= enemy.damageToBase;
        enemies.removeAt(i);
        if (soulSocietyLives <= 0) {
          soulSocietyLives = 0;
          isGameOver = true;
        }
        continue;
      }

      // Confuso (Shinji): anda de volta pelo caminho
      final confused = enemy.isConfused;
      final targetPoint =
          confused ? waypoints[enemy.waypointIndex] : waypoints[enemy.waypointIndex + 1];
      final diffVec = targetPoint - enemy.position;
      final distance = diffVec.distance;

      if (distance < max(5.0, enemy.currentSpeed * dt)) {
        if (confused) {
          if (enemy.waypointIndex > 0) enemy.waypointIndex--;
        } else {
          enemy.waypointIndex++;
        }
      } else if (enemy.currentSpeed > 0) {
        final dir = diffVec / distance;
        enemy.position += dir * enemy.currentSpeed * dt;
      }
    }
  }

  void _updateTowers(double dt) {
    for (final tower in towers) {
      if (tower.superTimer < tower.superCooldown) {
        tower.superTimer = min(tower.superCooldown, tower.superTimer + dt);
      }
      if (tower.superBuffTimer > 0) {
        tower.superBuffTimer -= dt;
      }

      // Atordoada: não ataca
      if (tower.stunTimer > 0) {
        tower.stunTimer -= dt;
        continue;
      }

      if (tower.cooldownTimer > 0) {
        tower.cooldownTimer -= dt;
        continue;
      }

      final inRange = enemies
          .where((e) => (e.position - tower.position).distance <= tower.range)
          .toList();

      if (inRange.isEmpty) continue;

      if (tower.type == TowerType.soiFon) {
        // Assassina: mira no inimigo com mais vida
        inRange.sort((a, b) => b.hp.compareTo(a.hp));
        _fireProjectile(tower, inRange.first);
      } else if (tower.type == TowerType.mayuri) {
        // Prefere alvos ainda não envenenados, para espalhar o veneno
        inRange.sort((a, b) {
          final pa = a.poisonTimer > 0 ? 1 : 0;
          final pb = b.poisonTimer > 0 ? 1 : 0;
          if (pa != pb) return pa.compareTo(pb);
          return b.waypointIndex.compareTo(a.waypointIndex);
        });
        for (final target in inRange.take(1 + tower.level)) {
          _fireProjectile(tower, target);
        }
      } else if (tower.type == TowerType.shinji) {
        // Prefere alvos ainda não confusos
        inRange.sort((a, b) {
          final ca = a.isConfused ? 1 : 0;
          final cb = b.isConfused ? 1 : 0;
          if (ca != cb) return ca.compareTo(cb);
          return b.waypointIndex.compareTo(a.waypointIndex);
        });
        _fireProjectile(tower, inRange.first);
      } else {
        inRange.sort((a, b) => b.waypointIndex.compareTo(a.waypointIndex));
        if (tower.type == TowerType.byakuya) {
          for (final target in inRange.take(2 + tower.level)) {
            _fireProjectile(tower, target);
          }
        } else {
          _fireProjectile(tower, inRange.first);
        }
      }

      tower.cooldownTimer = tower.fireRate;
    }
  }

  void _fireProjectile(Tower tower, Enemy target) {
    double speed = 430;
    double radius = 5.5;
    double slow = 0;
    double poison = 0;
    double freezeChance = 0;
    double chain = 0;
    double splash = tower.splashRadius;
    double confuseChance = 0;
    double confuseSeconds = 0;
    int weight = 0;
    bool mark = false;

    switch (tower.type) {
      case TowerType.rukia:
        slow = 2.1;
        break;
      case TowerType.soiFon:
        speed = 620;
        mark = true;
        break;
      case TowerType.komamura:
        speed = 340;
        radius = 9;
        break;
      case TowerType.renji:
        speed = 500;
        chain = 0.6;
        break;
      case TowerType.hitsugaya:
        speed = 460;
        slow = 1.2;
        freezeChance = 0.25;
        break;
      case TowerType.mayuri:
        speed = 380;
        poison = tower.damage * 1.4;
        break;
      case TowerType.kira:
        speed = 420;
        slow = 1.4;
        weight = 1;
        break;
      case TowerType.ikkaku:
        speed = 720; // golpe quase instantâneo
        radius = 7;
        break;
      case TowerType.shinji:
        speed = 440;
        confuseChance = 0.3 + (tower.level - 1) * 0.1;
        confuseSeconds = 1.6;
        break;
      case TowerType.ichigo:
      case TowerType.byakuya:
        break;
    }

    projectiles.add(Projectile(
      position: tower.position,
      target: target,
      speed: speed,
      damage: tower.damage,
      color: tower.color,
      radius: radius,
      slowSeconds: slow,
      appliesMark: mark,
      splashRadius: splash,
      poisonDps: poison,
      freezeChance: freezeChance,
      chainFactor: chain,
      weight: weight,
      confuseChance: confuseChance,
      confuseSeconds: confuseSeconds,
    ));
  }

  List<Enemy> _enemiesInSuperRange(Tower tower) {
    return enemies
        .where((e) => (e.position - tower.position).distance <= tower.superRange)
        .toList();
  }

  // Inimigo no centro do maior aglomerado
  Enemy _densestEnemy(List<Enemy> targets, double radius) {
    Enemy best = targets.first;
    int bestCount = 0;
    for (final e in targets) {
      final n = enemies.where((o) => (o.position - e.position).distance <= radius).length;
      if (n > bestCount || (n == bestCount && e.waypointIndex > best.waypointIndex)) {
        best = e;
        bestCount = n;
      }
    }
    return best;
  }

  void _activateSuper(Tower tower) {
    if (!tower.isSuperReady || isGameOver || isPaused) return;

    if (tower.isStunned) {
      setState(() => _showBanner('${tower.info.shortName} está atordoado!'));
      return;
    }

    final targets = _enemiesInSuperRange(tower);
    if (targets.isEmpty) {
      setState(() => _showBanner('Nenhum inimigo no alcance do super!'));
      return;
    }

    setState(() {
      tower.superTimer = 0.0;
      _showBanner('${tower.name.toUpperCase()}: ${tower.superName.toUpperCase()}!');

      switch (tower.type) {
        case TowerType.ichigo:
          tower.superBuffTimer = 4.0;
          effects.add(SlashEffect(position: tower.position, color: Colors.orangeAccent, maxRadius: 85));
          targets.sort((a, b) => b.waypointIndex.compareTo(a.waypointIndex));
          projectiles.add(Projectile(
            position: tower.position,
            target: targets.first,
            speed: 560,
            damage: tower.damage * 3.5,
            color: Colors.deepOrangeAccent,
            radius: 13,
            isSuper: true,
          ));
          break;

        case TowerType.rukia:
          effects.add(SlashEffect(position: tower.position, color: Colors.cyanAccent, maxRadius: tower.superRange));
          for (final enemy in targets) {
            enemy.applyFreeze(2.6);
            enemy.slowTimer = 4.5;
            effects.add(SlashEffect(position: enemy.position, color: Colors.cyanAccent, maxRadius: enemy.radius * 2.4));
            _damageEnemy(enemy, tower.damage * 2.2);
          }
          break;

        case TowerType.byakuya:
          effects.add(SlashEffect(position: tower.position, color: Colors.pinkAccent, maxRadius: tower.superRange));
          for (final enemy in targets) {
            effects.add(SlashEffect(position: enemy.position, color: Colors.pinkAccent, maxRadius: enemy.radius * 2.6));
            _damageEnemy(enemy, tower.damage * 2.8);
          }
          break;

        case TowerType.soiFon:
          targets.sort((a, b) => b.hp.compareTo(a.hp));
          final victim = targets.first;
          final percent = victim.isBoss ? 0.06 : 0.22;
          effects.add(SlashEffect(position: tower.position, color: Colors.yellowAccent, maxRadius: 45));
          effects.add(SlashEffect(position: victim.position, color: Colors.yellowAccent, maxRadius: victim.radius * 3));
          victim.markTimer = 4.0;
          _damageEnemy(victim, victim.maxHp * percent + tower.damage * 3);
          break;

        case TowerType.komamura:
          final best = _densestEnemy(targets, 90);
          final center = best.position;
          effects.add(SlashEffect(position: tower.position, color: Colors.lightGreenAccent, maxRadius: 45));
          effects.add(SlashEffect(position: center, color: Colors.lightGreenAccent, maxRadius: 90));
          for (final e in [...enemies]) {
            if ((e.position - center).distance <= 90) {
              e.applyFreeze(1.5);
              _damageEnemy(e, tower.damage * 4);
            }
          }
          break;

        case TowerType.renji:
          // Hikotsu Taiho: raio em linha na direção do inimigo mais avançado
          targets.sort((a, b) => b.waypointIndex.compareTo(a.waypointIndex));
          final aim = targets.first.position - tower.position;
          final len = aim.distance;
          final dir = len == 0 ? const Offset(1, 0) : aim / len;
          final end = tower.position + dir * tower.superRange;
          for (int k = 1; k <= 7; k++) {
            effects.add(SlashEffect(
              position: tower.position + dir * (tower.superRange * k / 7),
              color: Colors.redAccent,
              maxRadius: 26,
            ));
          }
          for (final e in [...enemies]) {
            if (_distToSegment(e.position, tower.position, end) <= 24 + e.radius * 0.5) {
              _damageEnemy(e, tower.damage * 4.0);
            }
          }
          break;

        case TowerType.hitsugaya:
          // Sennen Hyoro: campo de gelo no maior aglomerado
          final spot = _densestEnemy(targets, 80).position;
          final zoneRadius = 80.0 + (tower.level - 1) * 15;
          zones.add(Zone(
            position: spot,
            radius: zoneRadius,
            duration: 6.0,
            dps: tower.damage * 1.3,
            color: Colors.lightBlueAccent,
          ));
          effects.add(SlashEffect(position: spot, color: Colors.lightBlueAccent, maxRadius: zoneRadius));
          for (final e in [...enemies]) {
            if ((e.position - spot).distance <= zoneRadius) {
              e.applyFreeze(1.2);
            }
          }
          break;

        case TowerType.mayuri:
          effects.add(SlashEffect(position: tower.position, color: Colors.purpleAccent, maxRadius: tower.superRange));
          for (final e in targets) {
            e.poisonTimer = 6.0;
            e.poisonDps = max(e.poisonDps, tower.damage * 2.5);
            effects.add(SlashEffect(position: e.position, color: Colors.purpleAccent, maxRadius: e.radius * 2.2));
          }
          break;

        case TowerType.kira:
          // Peso máximo em todos no alcance
          effects.add(SlashEffect(position: tower.position, color: tower.color, maxRadius: tower.superRange));
          for (final e in targets) {
            e.addWeight(6, seconds: 6.0);
            effects.add(SlashEffect(position: e.position, color: tower.color, maxRadius: e.radius * 2.2));
            _damageEnemy(e, tower.damage * 1.5);
          }
          break;

        case TowerType.ikkaku:
          // Ryumon Hozukimaru: parte o inimigo mais forte e quem estiver perto dele
          targets.sort((a, b) => b.hp.compareTo(a.hp));
          final center = targets.first.position;
          effects.add(SlashEffect(position: tower.position, color: tower.color, maxRadius: 45));
          effects.add(SlashEffect(position: center, color: tower.color, maxRadius: 75));
          for (final e in [...enemies]) {
            if ((e.position - center).distance <= 75) {
              _damageEnemy(e, tower.damage * 5);
            }
          }
          break;

        case TowerType.shinji:
          // Sakanade Sakasama no Sekai: inverte todos no alcance
          effects.add(SlashEffect(position: tower.position, color: tower.color, maxRadius: tower.superRange));
          for (final e in targets) {
            e.applyConfuse(3.5);
            effects.add(SlashEffect(position: e.position, color: tower.color, maxRadius: e.radius * 2.2));
            _damageEnemy(e, tower.damage * 2.0);
          }
          break;
      }
    });
  }

  // ==========================================
  // ORIHIME: SOTEN KISSHUN (poder especial global)
  // Cura todas as torres feridas e remove o atordoamento.
  // ==========================================
  void _castOrihime() {
    if (isGameOver || isPaused) return;

    if (orihimeCd > 0) {
      setState(() => _showBanner('Orihime em recarga: ${orihimeCd.ceil()}s'));
      return;
    }
    if (reiatsu < kOrihimeCost) {
      setState(() => _showBanner('Reiatsu insuficiente! ($kOrihimeCost ⚡)'));
      return;
    }
    final hurt = towers.where((t) => t.hp < t.maxHp || t.isStunned).toList();
    if (hurt.isEmpty) {
      setState(() => _showBanner('Nenhuma torre ferida para curar.'));
      return;
    }

    setState(() {
      reiatsu -= kOrihimeCost;
      orihimeCd = kOrihimeCooldown;
      for (final t in hurt) {
        t.hp = t.maxHp;
        t.stunTimer = 0.0;
        effects.add(SlashEffect(position: t.position, color: kOrihimeColor, maxRadius: 44));
        effects.add(SlashEffect(position: t.position, color: Colors.white, maxRadius: 28));
      }
      _showBanner('ORIHIME: SŌTEN KISSHUN — EU REJEITO! (${hurt.length} torre(s) curada(s))', seconds: 2.4);
    });
  }

  void _damageEnemy(Enemy enemy, double amount) {
    if (!enemies.contains(enemy)) return;
    enemy.hp -= amount;
    if (enemy.hp <= 0) {
      reiatsu += (enemy.reward * diff.rewardMult).round();
      enemies.remove(enemy);
      if (enemy.isBoss) {
        final c = _coins(bossCoins(enemy.type));
        profile.addCoins(c);
        runCoins += c;
        effects.add(SlashEffect(position: enemy.position, color: Colors.amberAccent, maxRadius: 90));
        _showBanner('${bossName(enemy.type).toUpperCase()} DERROTADO! +$c 🪙', seconds: 3.0);
      }
    }
  }

  void _applyHit(Projectile proj) {
    final target = proj.target;
    double dmg = proj.damage;
    final hitPos = target.position;

    if (proj.slowSeconds > 0) {
      target.slowTimer = max(target.slowTimer, proj.slowSeconds);
    }
    if (proj.weight > 0) {
      target.addWeight(proj.weight);
    }
    if (proj.poisonDps > 0) {
      target.poisonTimer = 4.0;
      target.poisonDps = max(target.poisonDps, proj.poisonDps);
    }
    if (proj.freezeChance > 0 && _rng.nextDouble() < proj.freezeChance) {
      target.applyFreeze(0.9);
      effects.add(SlashEffect(position: hitPos, color: Colors.lightBlueAccent, maxRadius: target.radius * 2));
    }
    if (proj.confuseChance > 0 && _rng.nextDouble() < proj.confuseChance) {
      target.applyConfuse(proj.confuseSeconds);
      effects.add(SlashEffect(position: hitPos, color: proj.color, maxRadius: target.radius * 2.2));
    }
    if (proj.appliesMark) {
      if (target.markTimer > 0) {
        dmg *= 3; // 2º golpe na marca
        target.markTimer = 0;
        effects.add(SlashEffect(position: hitPos, color: proj.color, maxRadius: target.radius * 2.2));
      } else {
        target.markTimer = 4.0;
      }
    }
    if (proj.isSuper) {
      effects.add(SlashEffect(position: hitPos, color: proj.color, maxRadius: 70));
    }

    if (proj.splashRadius > 0) {
      effects.add(SlashEffect(position: hitPos, color: proj.color, maxRadius: proj.splashRadius));
      for (final e in [...enemies]) {
        if ((e.position - hitPos).distance <= proj.splashRadius) {
          _damageEnemy(e, dmg);
        }
      }
    } else {
      _damageEnemy(target, dmg);
      if (proj.chainFactor > 0) {
        Enemy? next;
        double best = 70;
        for (final e in enemies) {
          if (e == target) continue;
          final d = (e.position - hitPos).distance;
          if (d < best) {
            best = d;
            next = e;
          }
        }
        final n = next;
        if (n != null) {
          effects.add(SlashEffect(position: n.position, color: proj.color, maxRadius: n.radius * 1.8));
          _damageEnemy(n, dmg * proj.chainFactor);
        }
      }
    }
  }

  void _updateProjectiles(double dt) {
    for (int i = projectiles.length - 1; i >= 0; i--) {
      final proj = projectiles[i];

      if (!enemies.contains(proj.target)) {
        projectiles.removeAt(i);
        continue;
      }

      final diffVec = proj.target.position - proj.position;
      final distance = diffVec.distance;

      if (distance < 13.0 || distance <= proj.speed * dt) {
        _applyHit(proj);
        projectiles.removeAt(i);
      } else {
        final dir = diffVec / distance;
        proj.position += dir * proj.speed * dt;
      }
    }
  }

  void _updateZones(double dt) {
    for (int i = zones.length - 1; i >= 0; i--) {
      final z = zones[i];
      z.timeLeft -= dt;
      if (z.timeLeft <= 0) {
        zones.removeAt(i);
        continue;
      }
      for (final e in [...enemies]) {
        if ((e.position - z.position).distance <= z.radius) {
          e.slowTimer = max(e.slowTimer, 0.3);
          _damageEnemy(e, z.dps * dt);
        }
      }
    }
  }

  void _updateEffects(double dt) {
    for (int i = effects.length - 1; i >= 0; i--) {
      effects[i].age += dt;
      if (effects[i].isDone) {
        effects.removeAt(i);
      }
    }
    for (int i = beams.length - 1; i >= 0; i--) {
      beams[i].age += dt;
      if (beams[i].isDone) {
        beams.removeAt(i);
      }
    }
  }

  // ==========================================
  // INTERAÇÕES DO USUÁRIO
  // ==========================================
  void _onArenaTap(TapDownDetails details) {
    if (isGameOver || _grid == null) return;
    final cell = _grid!.cellAt(details.localPosition);

    // Modo "mover torre"
    if (movingTower != null) {
      final tower = movingTower!;
      if (cell == null || !_isCellFree(cell, ignore: tower)) {
        setState(() => _showBanner('Bloco inválido!'));
        return;
      }
      setState(() {
        tower.col = cell.x;
        tower.row = cell.y;
        tower.position = _grid!.center(cell.x, cell.y);
        tower.cooldownTimer = 1.0;
        movingTower = null;
        _showBanner('${tower.info.shortName} reposicionado!');
      });
      return;
    }

    if (cell != null) {
      final existing = _towerAtCell(cell);
      if (existing != null) {
        setState(() {
          selectedPlacedTower = existing;
          selectedShopTower = null;
        });
        return;
      }
    }

    if (selectedShopTower != null) {
      final cost = towerInfo[selectedShopTower!]!.cost;
      if (cell == null || !_isCellFree(cell)) {
        setState(() => _showBanner('Bloco inválido!'));
        return;
      }
      if (reiatsu < cost) {
        setState(() => _showBanner('Reiatsu insuficiente!'));
        return;
      }
      setState(() {
        reiatsu -= cost;
        final newTower = Tower(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          type: selectedShopTower!,
          col: cell.x,
          row: cell.y,
          position: _grid!.center(cell.x, cell.y),
          invested: cost,
        );
        towers.add(newTower);
        selectedPlacedTower = newTower;
        selectedShopTower = null;
      });
    } else {
      setState(() {
        selectedPlacedTower = null;
      });
    }
  }

  void _upgradeSelectedTower() {
    if (selectedPlacedTower == null) return;
    final tower = selectedPlacedTower!;
    if (tower.level < 3 && reiatsu >= tower.upgradeCost) {
      setState(() {
        final cost = tower.upgradeCost;
        reiatsu -= cost;
        tower.invested += cost;
        tower.level++;
        tower.hp += kTowerHpPerLevel; // mais vida máxima (e cura o bônus)
        _showBanner('${tower.name} alcançou ${tower.formName}!');
      });
    }
  }

  void _sellSelectedTower() {
    final tower = selectedPlacedTower;
    if (tower == null) return;
    setState(() {
      final refund = tower.sellValue;
      reiatsu += refund;
      towers.remove(tower);
      selectedPlacedTower = null;
      if (movingTower == tower) movingTower = null;
      _showBanner('${tower.info.shortName} vendido! +$refund ⚡');
    });
  }

  void _toggleMoveSelectedTower() {
    final tower = selectedPlacedTower;
    if (tower == null) return;
    setState(() {
      if (movingTower == tower) {
        movingTower = null;
      } else {
        movingTower = tower;
        _showBanner('Toque em um bloco livre para mover');
      }
    });
  }

  void _togglePause() {
    setState(() => isPaused = !isPaused);
  }

  void _toggleSpeed() {
    setState(() => gameSpeed = gameSpeed == 1 ? 2 : 1);
  }

  Future<void> _openUraharaShop() async {
    final wasPaused = isPaused;
    setState(() => isPaused = true);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UraharaShopScreen()));
    if (!mounted) return;
    setState(() => isPaused = wasPaused);
  }

  Future<void> _confirmExit() async {
    final wasPaused = isPaused;
    setState(() => isPaused = true);
    final exit = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sair da partida?'),
        content: const Text('O progresso desta partida será perdido. Suas moedas Kan e torres compradas continuam salvas.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Continuar')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sair')),
        ],
      ),
    );
    if (!mounted) return;
    if (exit == true) {
      Navigator.of(context).pop();
    } else {
      setState(() => isPaused = wasPaused);
    }
  }

  void _changeDifficulty() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const DifficultyScreen()),
    );
  }

  void _resetGame() {
    setState(() {
      reiatsu = diff.startReiatsu;
      soulSocietyLives = diff.lives;
      wave = 0;
      runCoins = 0;
      mapIndex = 0;
      orihimeCd = 0.0;
      isWaveActive = false;
      isGameOver = false;
      isPaused = false;
      gameSpeed = 1;
      nextWaveTimer = -1;
      bannerMessage = null;
      towers.clear();
      enemies.clear();
      projectiles.clear();
      effects.clear();
      beams.clear();
      zones.clear();
      _spawnQueue.clear();
      selectedShopTower = null;
      selectedPlacedTower = null;
      movingTower = null;
      if (_arenaSize != Size.zero) _rebuildGrid();
    });
  }

  // ==========================================
  // CONSTRUÇÃO DA INTERFACE (UI)
  // ==========================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildTopHUD(),
            _buildSupersBar(),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final newSize = Size(constraints.maxWidth, constraints.maxHeight);
                  if (_grid == null || newSize != _arenaSize) {
                    _arenaSize = newSize;
                    _rebuildGrid();
                  }
                  return GestureDetector(
                    onTapDown: _onArenaTap,
                    child: Stack(
                      children: [
                        CustomPaint(
                          size: _arenaSize,
                          painter: GamePainter(
                            grid: _grid!,
                            showGrid: selectedShopTower != null || movingTower != null,
                            towers: towers,
                            enemies: enemies,
                            projectiles: projectiles,
                            effects: effects,
                            beams: beams,
                            zones: zones,
                            selectedTower: selectedPlacedTower,
                            movingTower: movingTower,
                          ),
                        ),
                        const Positioned(top: 8, left: 8, child: CoinChip()),
                        if (bannerMessage != null) _buildBanner(),
                        if (isPaused && !isGameOver) _buildPausedLabel(),
                        _buildTimeControls(),
                        if (selectedPlacedTower != null) _buildUpgradePanel(),
                        if (isGameOver) _buildGameOverOverlay(),
                      ],
                    ),
                  );
                },
              ),
            ),
            _buildBottomShop(),
          ],
        ),
      ),
    );
  }

  Widget _buildTopHUD() {
    String waveLabel;
    if (isWaveActive) {
      waveLabel = 'Em Combate';
    } else if (nextWaveTimer > 0) {
      waveLabel = 'Próxima em ${nextWaveTimer.ceil()}s';
    } else {
      waveLabel = 'Iniciar Wave';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: const Color(0xFF1A1D2B),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Icon(Icons.favorite, color: Colors.redAccent, size: 20),
              const SizedBox(width: 6),
              Text('$soulSocietyLives', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(width: 16),
              const Icon(Icons.bolt, color: Colors.cyanAccent, size: 22),
              const SizedBox(width: 2),
              Text('$reiatsu',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.cyanAccent)),
            ],
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Wave $wave', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              Text(
                'Mapa ${mapIndex + 1} • ${diff.name}',
                style: TextStyle(fontSize: 10, color: diff.color.withOpacity(0.85)),
              ),
            ],
          ),
          ElevatedButton.icon(
            onPressed: isWaveActive ? null : _startNextWave,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orangeAccent,
              foregroundColor: Colors.black,
            ),
            icon: Icon(nextWaveTimer > 0 ? Icons.skip_next : Icons.play_arrow),
            label: Text(waveLabel),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeControls() {
    Widget button({required Widget child, required VoidCallback onTap, bool active = false}) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          width: 42,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? Colors.amberAccent.withOpacity(0.25) : const Color(0xCC1A1D2B),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? Colors.amberAccent : Colors.white24),
          ),
          child: child,
        ),
      );
    }

    return Positioned(
      left: 10,
      bottom: 10,
      child: Row(
        children: [
          button(
            onTap: _togglePause,
            active: isPaused,
            child: Icon(isPaused ? Icons.play_arrow : Icons.pause, size: 20),
          ),
          const SizedBox(width: 8),
          button(
            onTap: _toggleSpeed,
            active: gameSpeed == 2,
            child: Text('${gameSpeed}x', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          ),
          const SizedBox(width: 8),
          button(
            onTap: _openUraharaShop,
            child: const Icon(Icons.storefront, size: 20, color: Colors.amberAccent),
          ),
          const SizedBox(width: 8),
          button(
            onTap: _confirmExit,
            child: const Icon(Icons.home, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildPausedLabel() {
    return const Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Text(
            'PAUSADO',
            style: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.bold,
              color: Colors.white54,
              letterSpacing: 4,
            ),
          ),
        ),
      ),
    );
  }

  // Botão do poder especial da Orihime (sempre visível)
  Widget _buildOrihimeButton() {
    final onCd = orihimeCd > 0;
    final canAfford = reiatsu >= kOrihimeCost;
    final ready = !onCd && canAfford;
    final progress = onCd ? (1 - orihimeCd / kOrihimeCooldown).clamp(0.0, 1.0) : 1.0;

    return GestureDetector(
      onTap: _castOrihime,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: ready ? kOrihimeColor.withOpacity(0.24) : const Color(0xFF23283A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: ready ? kOrihimeColor : Colors.white12, width: ready ? 1.5 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.healing, size: 16, color: ready ? kOrihimeColor : Colors.white54),
            const SizedBox(width: 6),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Orihime: Sōten Kisshun ($kOrihimeCost ⚡)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: ready ? Colors.white : Colors.white60,
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  width: 150,
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    backgroundColor: Colors.black45,
                    valueColor: const AlwaysStoppedAnimation<Color>(kOrihimeColor),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSupersBar() {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      color: const Color(0xFF151824),
      child: Row(
        children: [
          _buildOrihimeButton(),
          const SizedBox(width: 8),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: towers.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final tower = towers[index];
                final ready = tower.isSuperReady && !tower.isStunned;
                return GestureDetector(
                  onTap: tower.isSuperReady ? () => _activateSuper(tower) : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: ready ? tower.color.withOpacity(0.24) : const Color(0xFF23283A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: ready ? tower.color : Colors.white12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          tower.isStunned
                              ? Icons.flash_off
                              : (tower.isSuperReady ? Icons.auto_awesome : Icons.hourglass_bottom),
                          size: 16,
                          color: tower.isStunned
                              ? Colors.purpleAccent
                              : (ready ? tower.color : Colors.white54),
                        ),
                        const SizedBox(width: 6),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${tower.info.shortName}: ${tower.superName}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: ready ? Colors.white : Colors.white60,
                              ),
                            ),
                            const SizedBox(height: 2),
                            SizedBox(
                              width: 90,
                              child: LinearProgressIndicator(
                                value: tower.superProgress,
                                minHeight: 4,
                                backgroundColor: Colors.black45,
                                valueColor: AlwaysStoppedAnimation<Color>(tower.color),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBanner() {
    return Positioned(
      top: 40,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.78),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.orangeAccent.withOpacity(0.6)),
            ),
            child: Text(
              bannerMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.amberAccent,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomShop() {
    final available = TowerType.values.where(profile.has).toList();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      color: const Color(0xFF1A1D2B),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final type in available) ...[
              _buildShopItem(type),
              const SizedBox(width: 8),
            ],
            _buildUraharaLink(),
          ],
        ),
      ),
    );
  }

  Widget _buildUraharaLink() {
    return GestureDetector(
      onTap: _openUraharaShop,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF252A3D),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.amberAccent.withOpacity(0.5), width: 2),
        ),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.storefront, size: 34, color: Colors.amberAccent),
            SizedBox(height: 2),
            Text('Urahara', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.amberAccent)),
            Text('mais torres', style: TextStyle(fontSize: 11, color: Colors.white70)),
            SizedBox(height: 2),
            Text('🪙', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildShopItem(TowerType type) {
    final info = towerInfo[type]!;
    final isSelected = selectedShopTower == type;
    final canAfford = reiatsu >= info.cost;

    return GestureDetector(
      onTap: () {
        if (!canAfford) return;
        setState(() {
          selectedPlacedTower = null;
          movingTower = null;
          selectedShopTower = isSelected ? null : type;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? info.color.withOpacity(0.25) : const Color(0xFF252A3D),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? info.color : (canAfford ? Colors.white24 : Colors.red.withOpacity(0.3)),
            width: 2,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 34,
              height: 34,
              child: CustomPaint(
                painter: CharacterSpritePainter(type: type, level: 1),
              ),
            ),
            const SizedBox(height: 2),
            Text(info.shortName, style: TextStyle(fontWeight: FontWeight.bold, color: info.color)),
            Text(info.desc, style: const TextStyle(fontSize: 11, color: Colors.white70)),
            const SizedBox(height: 2),
            Text(
              '${info.cost} ⚡',
              style: TextStyle(fontWeight: FontWeight.bold, color: canAfford ? Colors.cyanAccent : Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpgradePanel() {
    final tower = selectedPlacedTower!;
    final isMax = tower.level >= 3;
    final canAfford = reiatsu >= tower.upgradeCost;
    final isMoving = movingTower == tower;
    final superOk = tower.isSuperReady && !tower.isStunned;

    return Positioned(
      top: 52,
      right: 12,
      child: Container(
        width: 230,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xEE1A1D2B),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tower.color, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(tower.name, style: TextStyle(fontWeight: FontWeight.bold, color: tower.color)),
                GestureDetector(
                  onTap: () => setState(() {
                    selectedPlacedTower = null;
                    movingTower = null;
                  }),
                  child: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            Text('${tower.info.rank} • ${tower.formName} (Nv.${tower.level})', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Text(
              'Vida: ${tower.hp.ceil()}/${tower.maxHp.toInt()}${tower.isStunned ? "  •  ATORDOADO" : ""}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: tower.isStunned
                    ? Colors.purpleAccent
                    : (tower.hp < tower.maxHp * 0.4 ? Colors.redAccent : Colors.lightGreenAccent),
              ),
            ),
            Text(
              'Dano: ${tower.damage.toStringAsFixed(0)} | Alcance: ${tower.range.toInt()}',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
            Text(
              'Alcance do super: ${tower.superRange.toInt()}',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: superOk ? () => _activateSuper(tower) : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: superOk ? Colors.amberAccent : Colors.white12,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(Icons.flash_on, size: 16),
                label: Text(
                  tower.isSuperReady
                      ? 'SUPER: ${tower.superName}'
                      : 'Super ${(tower.superProgress * 100).toInt()}%',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: (!isMax && canAfford) ? _upgradeSelectedTower : null,
                style: ElevatedButton.styleFrom(backgroundColor: tower.color, foregroundColor: Colors.black),
                child: Text(
                  isMax
                      ? 'BANKAI MÁXIMO'
                      : 'Liberar ${tower.level == 1 ? "Shikai" : "Bankai"} (${tower.upgradeCost} ⚡)',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _toggleMoveSelectedTower,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: isMoving ? Colors.amberAccent : Colors.white,
                      side: BorderSide(color: isMoving ? Colors.amberAccent : Colors.white38),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    icon: Icon(isMoving ? Icons.close : Icons.open_with, size: 14),
                    label: Text(isMoving ? 'Cancelar' : 'Mover', style: const TextStyle(fontSize: 11)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _sellSelectedTower,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    icon: const Icon(Icons.sell, size: 14),
                    label: Text('Vender +${tower.sellValue}', style: const TextStyle(fontSize: 11)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGameOverOverlay() {
    return Container(
      color: Colors.black87,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'A SOUL SOCIETY CAIU!',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.redAccent),
            ),
            const SizedBox(height: 8),
            Text('Você sobreviveu até a Wave $wave (${diff.name})', style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 6),
            Text('Moedas Kan ganhas: $runCoins 🪙',
                style: const TextStyle(fontSize: 15, color: Colors.amberAccent)),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _resetGame,
              style: ElevatedButton.styleFrom(backgroundColor: Colors.orangeAccent, foregroundColor: Colors.black),
              child: const Text('Jogar Novamente'),
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _changeDifficulty,
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Dificuldade'),
                ),
                OutlinedButton.icon(
                  onPressed: _openUraharaShop,
                  icon: const Icon(Icons.storefront, size: 18),
                  label: const Text('Loja'),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.home, size: 18),
                  label: const Text('Menu'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// SPRITES VETORIAIS (SHINIGAMIS & HOLLOWS)
// ==========================================

class CharacterSpritePainter extends CustomPainter {
  final TowerType type;
  final int level;

  CharacterSpritePainter({required this.type, required this.level});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final scale = size.width / 44.0;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(scale);

    // Aura de Shikai / Bankai (centrada no bloco)
    if (level >= 2) {
      final auraColor = towerInfo[type]!.color;
      canvas.drawCircle(
        Offset.zero,
        level == 3 ? 21 : 18.5,
        Paint()
          ..color = auraColor.withOpacity(level == 3 ? 0.35 : 0.2)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        Offset.zero,
        level == 3 ? 21 : 18.5,
        Paint()
          ..color = auraColor
          ..strokeWidth = level == 3 ? 2.2 : 1.3
          ..style = PaintingStyle.stroke,
      );
    }

    // O boneco ocupa de y=-19 (cabelo) até y=16 (corpo): desloca 1.5 para centralizá-lo visualmente
    canvas.translate(0, 1.5);

    // Corpo / Shihakusho preto de Shinigami
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(-9, 1, 18, 15), const Radius.circular(5)),
      Paint()..color = const Color(0xFF1A1D26),
    );
    // Faixa branca na cintura
    canvas.drawRect(const Rect.fromLTWH(-8, 9, 16, 2.5), Paint()..color = Colors.white70);

    // Cabeça
    canvas.drawCircle(const Offset(0, -5), 7.5, Paint()..color = const Color(0xFFF6CBA8));

    // Detalhes específicos de cada personagem
    if (type == TowerType.ichigo) {
      final hair = Path()
        ..moveTo(-8, -6)
        ..lineTo(-10, -16)
        ..lineTo(-4, -12)
        ..lineTo(0, -19)
        ..lineTo(4, -12)
        ..lineTo(10, -16)
        ..lineTo(8, -6)
        ..close();
      canvas.drawPath(hair, Paint()..color = const Color(0xFFFF6D00));

      canvas.drawRect(
        const Rect.fromLTWH(9, -14, 3.5, 22),
        Paint()..color = level == 3 ? Colors.black : const Color(0xFF37474F),
      );
      if (level == 3) {
        canvas.drawRect(const Rect.fromLTWH(9.5, -14, 1.2, 22), Paint()..color = Colors.redAccent);
      }
    } else if (type == TowerType.rukia) {
      canvas.drawArc(
        const Rect.fromLTWH(-8.5, -14, 17, 13),
        3.14,
        3.14,
        true,
        Paint()..color = const Color(0xFF14161F),
      );
      canvas.drawLine(
        const Offset(-11, 12),
        const Offset(-11, -12),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
    } else if (type == TowerType.byakuya) {
      canvas.drawArc(
        const Rect.fromLTWH(-8, -13, 16, 12),
        3.14,
        3.14,
        true,
        Paint()..color = const Color(0xFF181A24),
      );
      canvas.drawRect(const Rect.fromLTWH(-3, -15, 6, 3), Paint()..color = Colors.white);
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-10, 1, 20, 12), const Radius.circular(4)),
        Paint()..color = Colors.white.withOpacity(0.9),
      );
    } else if (type == TowerType.soiFon) {
      canvas.drawArc(
        const Rect.fromLTWH(-8.5, -14, 17, 13),
        3.14,
        3.14,
        true,
        Paint()..color = const Color(0xFF14161F),
      );
      for (final side in [-1.0, 1.0]) {
        canvas.drawLine(
          Offset(side * 8, -6),
          Offset(side * 10, 5),
          Paint()
            ..color = const Color(0xFF14161F)
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(Offset(side * 10, 5.5), 1.7, Paint()..color = Colors.yellowAccent);
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-10, 1, 20, 12), const Radius.circular(4)),
        Paint()..color = Colors.white.withOpacity(0.9),
      );
      canvas.drawLine(
        const Offset(12, 13),
        const Offset(12, -6),
        Paint()
          ..color = Colors.yellowAccent
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round,
      );
    } else if (type == TowerType.komamura) {
      final fur = Paint()..color = const Color(0xFF9C6B3F);
      canvas.drawPath(
        Path()
          ..moveTo(-8, -9)
          ..lineTo(-7, -19)
          ..lineTo(-2, -12)
          ..close(),
        fur,
      );
      canvas.drawPath(
        Path()
          ..moveTo(8, -9)
          ..lineTo(7, -19)
          ..lineTo(2, -12)
          ..close(),
        fur,
      );
      canvas.drawCircle(const Offset(0, -5), 8.5, fur);
      canvas.drawOval(const Rect.fromLTWH(-4.5, -4, 9, 7), Paint()..color = const Color(0xFFE6C9A0));
      canvas.drawCircle(const Offset(0, -2.2), 1.2, Paint()..color = Colors.black87);
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-11, 3, 22, 11), const Radius.circular(4)),
        Paint()..color = Colors.white.withOpacity(0.9),
      );
    } else if (type == TowerType.renji) {
      // Cabelo vermelho + rabo de cavalo
      final red = Paint()..color = const Color(0xFFD32F2F);
      canvas.drawArc(const Rect.fromLTWH(-8.5, -15, 17, 14), 3.14, 3.14, true, red);
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-2, -19, 4, 6), const Radius.circular(2)),
        red,
      );
      // Bandana branca
      canvas.drawRect(const Rect.fromLTWH(-7.5, -8.5, 15, 2.4), Paint()..color = Colors.white);
      // Zabimaru (lâmina segmentada)
      for (int i = 0; i < 4; i++) {
        canvas.drawRect(
          Rect.fromLTWH(10.5, -13.0 + i * 6.0, 3, 4.5),
          Paint()..color = level == 3 ? Colors.redAccent : const Color(0xFFB71C1C),
        );
      }
    } else if (type == TowerType.hitsugaya) {
      // Cabelo branco espetado
      final hair = Path()
        ..moveTo(-8, -6)
        ..lineTo(-9, -14)
        ..lineTo(-4, -11)
        ..lineTo(-1, -17)
        ..lineTo(3, -11)
        ..lineTo(8, -14)
        ..lineTo(8, -6)
        ..close();
      canvas.drawPath(hair, Paint()..color = const Color(0xFFE3F2FD));
      // Haori branco
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-10, 1, 20, 12), const Radius.circular(4)),
        Paint()..color = Colors.white.withOpacity(0.9),
      );
      // Hyorinmaru (lâmina de gelo)
      canvas.drawLine(
        const Offset(-11, 13),
        const Offset(-11, -12),
        Paint()
          ..color = Colors.lightBlueAccent
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(const Offset(-11, 10), 2, Paint()..color = Colors.blueAccent);
    } else if (type == TowerType.mayuri) {
      // Rosto pintado de branco
      canvas.drawCircle(const Offset(0, -5), 7.6, Paint()..color = const Color(0xFFF5F5EE));
      // Coroa dourada de chifres
      final crown = Path()
        ..moveTo(-7, -9)
        ..lineTo(-9, -17)
        ..lineTo(-3, -11)
        ..lineTo(0, -18)
        ..lineTo(3, -11)
        ..lineTo(9, -17)
        ..lineTo(7, -9)
        ..close();
      canvas.drawPath(crown, Paint()..color = const Color(0xFFFFC107));
      // Haori branco + gola dourada
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-10, 1, 20, 12), const Radius.circular(4)),
        Paint()..color = Colors.white.withOpacity(0.9),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-6.5, 2.5, 13, 3.5), const Radius.circular(2)),
        Paint()..color = const Color(0xFFFFC107),
      );
      // Marca preta no queixo
      canvas.drawRect(const Rect.fromLTWH(-1, 0, 2, 2.2), Paint()..color = Colors.black87);
    } else if (type == TowerType.kira) {
      // Cabelo loiro com franja cobrindo o olho direito
      final blond = Paint()..color = const Color(0xFFFFD54F);
      canvas.drawArc(const Rect.fromLTWH(-8.5, -14, 17, 13), 3.14, 3.14, true, blond);
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(0.5, -11, 7.5, 9), const Radius.circular(2)),
        blond,
      );
      // Wabisuke (lâmina com gancho)
      final blade = Paint()
        ..color = level == 3 ? const Color(0xFFB39DDB) : Colors.grey.shade300
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(-11, 13), const Offset(-11, -12), blade);
      canvas.drawLine(const Offset(-11, -12), const Offset(-7.5, -14.5), blade);
    } else if (type == TowerType.ikkaku) {
      // Careca, com sobrancelhas marcadas e brilho na cabeça
      canvas.drawCircle(const Offset(-2.5, -9.5), 1.5, Paint()..color = Colors.white30);
      final brow = Paint()
        ..color = Colors.black87
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(-5.2, -7.6), const Offset(-1.2, -6.8), brow);
      canvas.drawLine(const Offset(5.2, -7.6), const Offset(1.2, -6.8), brow);
      // Faixa vermelha na cintura
      canvas.drawRect(const Rect.fromLTWH(-8, 9, 16, 2.5), Paint()..color = Colors.redAccent);
      // Hozukimaru (lança)
      canvas.drawLine(
        const Offset(12, 14),
        const Offset(12, -14),
        Paint()
          ..color = const Color(0xFF8D6E63)
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawPath(
        Path()
          ..moveTo(10.2, -14)
          ..lineTo(12, -20)
          ..lineTo(13.8, -14)
          ..close(),
        Paint()..color = level == 3 ? Colors.redAccent : Colors.blueGrey.shade100,
      );
      canvas.drawCircle(const Offset(12, -12), 1.7, Paint()..color = Colors.redAccent);
    } else if (type == TowerType.shinji) {
      // Cabelo loiro liso na altura do ombro
      final blond = Paint()..color = const Color(0xFFFFE082);
      canvas.drawArc(const Rect.fromLTWH(-8.5, -14, 17, 13), 3.14, 3.14, true, blond);
      canvas.drawRect(const Rect.fromLTWH(-8.5, -8, 3.2, 9), blond);
      canvas.drawRect(const Rect.fromLTWH(5.3, -8, 3.2, 9), blond);
      // Haori branco
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-10, 1, 20, 12), const Radius.circular(4)),
        Paint()..color = Colors.white.withOpacity(0.9),
      );
      // Sorriso largo
      canvas.drawArc(
        const Rect.fromLTWH(-3.2, -3.6, 6.4, 4.2),
        0,
        3.14,
        false,
        Paint()
          ..color = Colors.black87
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
      // Sakanade (empunhadura rosa)
      canvas.drawLine(
        const Offset(11, 13),
        const Offset(11, -11),
        Paint()
          ..color = level == 3 ? Colors.pinkAccent : Colors.pink.shade200
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(const Offset(11, -12), 2.4, Paint()..color = Colors.pinkAccent);
    }

    // Olhos (o Kira esconde o olho direito atrás da franja)
    canvas.drawCircle(const Offset(-2.7, -4.5), 1.3, Paint()..color = Colors.black87);
    if (type != TowerType.kira) {
      canvas.drawCircle(const Offset(2.7, -4.5), 1.3, Paint()..color = Colors.black87);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CharacterSpritePainter oldDelegate) =>
      oldDelegate.type != type || oldDelegate.level != level;
}

// ==========================================
// RENDERIZAÇÃO CUSTOMIZADA (CANVAS)
// ==========================================

class GamePainter extends CustomPainter {
  final GridInfo grid;
  final bool showGrid;
  final List<Tower> towers;
  final List<Enemy> enemies;
  final List<Projectile> projectiles;
  final List<SlashEffect> effects;
  final List<BeamEffect> beams;
  final List<Zone> zones;
  final Tower? selectedTower;
  final Tower? movingTower;

  GamePainter({
    required this.grid,
    required this.showGrid,
    required this.towers,
    required this.enemies,
    required this.projectiles,
    required this.effects,
    required this.beams,
    required this.zones,
    required this.selectedTower,
    required this.movingTower,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _drawTiles(canvas);

    // Campos persistentes (gelo do Hitsugaya)
    for (final z in zones) {
      final fade = (z.timeLeft / z.duration).clamp(0.0, 1.0);
      canvas.drawCircle(z.position, z.radius, Paint()..color = z.color.withOpacity(0.10 + 0.12 * fade));
      canvas.drawCircle(
        z.position,
        z.radius,
        Paint()
          ..color = z.color.withOpacity(0.35 + 0.4 * fade)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    // Alcance da torre selecionada (+ alcance do super quando pronto)
    if (selectedTower != null) {
      final rangePaint = Paint()
        ..color = selectedTower!.color.withOpacity(0.15)
        ..style = PaintingStyle.fill;
      final rangeBorder = Paint()
        ..color = selectedTower!.color.withOpacity(0.55)
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;

      canvas.drawCircle(selectedTower!.position, selectedTower!.range, rangePaint);
      canvas.drawCircle(selectedTower!.position, selectedTower!.range, rangeBorder);

      if (selectedTower!.isSuperReady) {
        canvas.drawCircle(
          selectedTower!.position,
          selectedTower!.superRange,
          Paint()
            ..color = Colors.amberAccent.withOpacity(0.45)
            ..strokeWidth = 1.2
            ..style = PaintingStyle.stroke,
        );
      }
    }

    // Sprites das Torres (centralizados no bloco)
    final towerScale = (grid.cell / 44.0 * 0.98).clamp(0.5, 1.3);
    for (final tower in towers) {
      canvas.save();
      canvas.translate(tower.position.dx, tower.position.dy);
      canvas.scale(towerScale);
      if (tower == movingTower) {
        canvas.saveLayer(
          const Rect.fromLTWH(-30, -30, 60, 60),
          Paint()..color = Colors.white.withOpacity(0.45),
        );
      }
      final spritePainter = CharacterSpritePainter(type: tower.type, level: tower.level);
      spritePainter.paint(canvas, const Size(44, 44));
      if (tower == movingTower) canvas.restore();
      canvas.restore();

      _drawTowerStatus(canvas, tower);
    }

    // Inimigos
    for (final enemy in enemies) {
      _drawHollowSprite(canvas, enemy);
    }

    // Raios de ataque dos inimigos contra torres
    for (final b in beams) {
      final alpha = (1.0 - b.progress).clamp(0.0, 1.0);
      canvas.drawLine(
        b.from,
        b.to,
        Paint()
          ..color = b.color.withOpacity(alpha * 0.85)
          ..strokeWidth = 3.0 * (1.0 - b.progress * 0.5)
          ..strokeCap = StrokeCap.round,
      );
    }

    // Projéteis
    for (final proj in projectiles) {
      canvas.drawCircle(proj.position, proj.radius, Paint()..color = proj.color);
      if (proj.isSuper) {
        canvas.drawCircle(
          proj.position,
          proj.radius + 4,
          Paint()
            ..color = proj.color.withOpacity(0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
      }
    }

    // Efeitos visuais
    for (final effect in effects) {
      final currentRadius = effect.maxRadius * effect.progress;
      final alpha = (1.0 - effect.progress).clamp(0.0, 1.0);
      canvas.drawCircle(
        effect.position,
        currentRadius,
        Paint()
          ..color = effect.color.withOpacity(alpha * 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5 * (1.0 - effect.progress * 0.5),
      );
    }
  }

  // Barra de vida e indicador de atordoamento das torres
  void _drawTowerStatus(Canvas canvas, Tower tower) {
    if (tower.hp < tower.maxHp) {
      final w = grid.cell * 0.8;
      final left = tower.position.dx - w / 2;
      final top = tower.position.dy + grid.cell * 0.5 - 4;
      final pct = (tower.hp / tower.maxHp).clamp(0.0, 1.0);
      canvas.drawRect(Rect.fromLTWH(left, top, w, 3.5), Paint()..color = Colors.red.shade900);
      canvas.drawRect(
        Rect.fromLTWH(left, top, w * pct, 3.5),
        Paint()..color = pct > 0.4 ? Colors.lightGreenAccent : Colors.orangeAccent,
      );
    }

    if (tower.isStunned) {
      canvas.drawCircle(
        tower.position,
        grid.cell * 0.55,
        Paint()
          ..color = Colors.purpleAccent.withOpacity(0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final tp = TextPainter(
        text: TextSpan(text: '💫', style: TextStyle(fontSize: grid.cell * 0.45)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(tower.position.dx - tp.width / 2, tower.position.dy - grid.cell * 0.5 - tp.height * 0.6));
    }
  }

  // Blocos do mapa: caminho + espaços de construção
  void _drawTiles(Canvas canvas) {
    final occupied = <int>{
      for (final t in towers)
        if (t != movingTower) t.row * grid.cols + t.col,
    };

    final pathFill = Paint()..color = const Color(0xFF2B3044);
    final pathBorder = Paint()
      ..color = const Color(0xFF3E4563)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final padFill = Paint()..color = const Color(0xFF161927);
    final padBorder = Paint()
      ..color = const Color(0xFF1F2336)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    final freeFill = Paint()..color = Colors.greenAccent.withOpacity(0.12);
    final freeBorder = Paint()
      ..color = Colors.greenAccent.withOpacity(0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    final busyFill = Paint()..color = Colors.redAccent.withOpacity(0.14);
    final busyBorder = Paint()
      ..color = Colors.redAccent.withOpacity(0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;

    for (int r = 0; r < grid.rows; r++) {
      for (int c = 0; c < grid.cols; c++) {
        final rrect = RRect.fromRectAndRadius(grid.cellRect(c, r).deflate(1.0), const Radius.circular(3));
        final idx = r * grid.cols + c;

        if (grid.pathCells.contains(idx)) {
          canvas.drawRRect(rrect, pathFill);
          canvas.drawRRect(rrect, pathBorder);
        } else if (showGrid) {
          if (occupied.contains(idx)) {
            canvas.drawRRect(rrect, busyFill);
            canvas.drawRRect(rrect, busyBorder);
          } else {
            canvas.drawRRect(rrect, freeFill);
            canvas.drawRRect(rrect, freeBorder);
          }
        } else {
          canvas.drawRRect(rrect, padFill);
          canvas.drawRRect(rrect, padBorder);
        }
      }
    }
  }

  void _drawHollowSprite(Canvas canvas, Enemy enemy) {
    final pos = enemy.position;
    final r = enemy.radius;

    final bodyColor = enemy.isFrozen
        ? Colors.lightBlueAccent
        : (enemy.slowTimer > 0 ? Colors.cyan.shade200 : enemy.color);
    canvas.drawCircle(pos, r, Paint()..color = bodyColor);

    if (enemy.type == EnemyType.hollow) {
      final horn = Path()
        ..moveTo(pos.dx - r * 0.35, pos.dy - r * 0.8)
        ..lineTo(pos.dx, pos.dy - r * 1.45)
        ..lineTo(pos.dx + r * 0.35, pos.dy - r * 0.8)
        ..close();
      canvas.drawPath(horn, Paint()..color = Colors.white);
    } else if (enemy.type == EnemyType.adjuchas) {
      for (final side in [-1.0, 1.0]) {
        final horn = Path()
          ..moveTo(pos.dx + side * r * 0.3, pos.dy - r * 0.7)
          ..lineTo(pos.dx + side * r * 0.9, pos.dy - r * 1.4)
          ..lineTo(pos.dx + side * r * 0.75, pos.dy - r * 0.4)
          ..close();
        canvas.drawPath(horn, Paint()..color = const Color(0xFFFFCDD2));
      }
    } else if (enemy.type == EnemyType.fishbone) {
      // Espinhos de peixe-esqueleto no topo
      final spike = Paint()..color = const Color(0xFFD1C4E9);
      for (final dx in [-0.55, 0.0, 0.55]) {
        final p = Path()
          ..moveTo(pos.dx + r * (dx - 0.22), pos.dy - r * 0.8)
          ..lineTo(pos.dx + r * dx, pos.dy - r * 1.5)
          ..lineTo(pos.dx + r * (dx + 0.22), pos.dy - r * 0.8)
          ..close();
        canvas.drawPath(p, spike);
      }
      // Costelas
      final rib = Paint()
        ..color = Colors.white70
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      for (final dy in [0.2, 0.5, 0.8]) {
        canvas.drawLine(
          Offset(pos.dx - r * 0.55, pos.dy + r * dy),
          Offset(pos.dx + r * 0.55, pos.dy + r * dy),
          rib,
        );
      }
    } else if (enemy.type == EnemyType.arrancar) {
      // Fragmento de máscara na cabeça
      canvas.drawArc(
        Rect.fromCenter(center: Offset(pos.dx, pos.dy - r * 0.25), width: r * 1.7, height: r * 1.3),
        pi,
        pi,
        true,
        Paint()..color = Colors.white,
      );
      // Zanpakutō
      canvas.drawLine(
        Offset(pos.dx + r * 0.9, pos.dy + r * 0.9),
        Offset(pos.dx + r * 1.6, pos.dy - r * 0.9),
        Paint()
          ..color = Colors.black87
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
      // Brilho do Cero quando está para atacar
      if (enemy.attackTimer < 0.6 && enemy.attackTimer >= 0) {
        canvas.drawCircle(pos, r + 4, Paint()
          ..color = Colors.redAccent.withOpacity(0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
      }
    } else if (enemy.type == EnemyType.menosGrande) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: pos, width: r * 1.5, height: r * 1.85),
          Radius.circular(r * 0.5),
        ),
        Paint()..color = Colors.white,
      );
      canvas.drawRect(
        Rect.fromCenter(center: Offset(pos.dx, pos.dy + r * 0.25), width: r * 0.28, height: r * 0.85),
        Paint()..color = Colors.black87,
      );
    } else if (enemy.type == EnemyType.szayel) {
      canvas.drawArc(
        Rect.fromCenter(center: Offset(pos.dx, pos.dy - r * 0.1), width: r * 2.1, height: r * 2.0),
        pi,
        pi,
        true,
        Paint()..color = const Color(0xFFFF4081),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(pos.dx - r * 0.55, pos.dy - r * 0.75), width: r * 0.6, height: r * 0.5),
          Radius.circular(r * 0.2),
        ),
        Paint()..color = Colors.white,
      );
      final glasses = Paint()
        ..color = Colors.amberAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8;
      canvas.drawCircle(Offset(pos.dx - r * 0.38, pos.dy), r * 0.28, glasses);
      canvas.drawCircle(Offset(pos.dx + r * 0.38, pos.dy), r * 0.28, glasses);
      canvas.drawLine(Offset(pos.dx - r * 0.1, pos.dy), Offset(pos.dx + r * 0.1, pos.dy), glasses);
    } else if (enemy.type == EnemyType.aaroniero) {
      // Máscara de osso cobrindo metade de cima
      canvas.drawArc(
        Rect.fromCenter(center: pos, width: r * 2, height: r * 2),
        pi,
        pi,
        true,
        Paint()..color = Colors.white,
      );
      canvas.drawLine(
        Offset(pos.dx, pos.dy - r),
        Offset(pos.dx, pos.dy),
        Paint()
          ..color = Colors.black54
          ..strokeWidth = 1.5,
      );
      // Rostos das almas absorvidas (Glotonería)
      for (final a in [0.6, 1.57, 2.55]) {
        final fp = Offset(pos.dx + cos(a) * r * 0.72, pos.dy + sin(a) * r * 0.72);
        canvas.drawCircle(fp, r * 0.24, Paint()..color = const Color(0xFFCFD8DC));
        canvas.drawCircle(Offset(fp.dx - r * 0.07, fp.dy - r * 0.03), r * 0.04, Paint()..color = Colors.black87);
        canvas.drawCircle(Offset(fp.dx + r * 0.07, fp.dy - r * 0.03), r * 0.04, Paint()..color = Colors.black87);
      }
      if (enemy.hasteTimer > 0) {
        canvas.drawCircle(
          pos,
          r + 5,
          Paint()
            ..color = Colors.tealAccent.withOpacity(0.7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    } else if (enemy.type == EnemyType.grimmjow) {
      // Cabelo azul espetado
      final hair = Path()
        ..moveTo(pos.dx - r * 0.9, pos.dy - r * 0.3)
        ..lineTo(pos.dx - r * 1.1, pos.dy - r * 1.3)
        ..lineTo(pos.dx - r * 0.4, pos.dy - r * 0.8)
        ..lineTo(pos.dx, pos.dy - r * 1.5)
        ..lineTo(pos.dx + r * 0.4, pos.dy - r * 0.8)
        ..lineTo(pos.dx + r * 1.1, pos.dy - r * 1.3)
        ..lineTo(pos.dx + r * 0.9, pos.dy - r * 0.3)
        ..close();
      canvas.drawPath(hair, Paint()..color = const Color(0xFF29B6F6));
      // Máscara de mandíbula
      canvas.drawArc(
        Rect.fromCenter(center: Offset(pos.dx, pos.dy + r * 0.2), width: r * 1.8, height: r * 1.3),
        0,
        pi,
        true,
        Paint()..color = Colors.white,
      );
      final teeth = Paint()
        ..color = Colors.black54
        ..strokeWidth = 1.2;
      for (final dx in [-0.45, -0.15, 0.15, 0.45]) {
        canvas.drawLine(
          Offset(pos.dx + r * dx, pos.dy + r * 0.25),
          Offset(pos.dx + r * dx, pos.dy + r * 0.75),
          teeth,
        );
      }
      // Aura de investida
      if (enemy.hasteTimer > 0) {
        canvas.drawCircle(
          pos,
          r + 5,
          Paint()
            ..color = Colors.lightBlueAccent.withOpacity(0.8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
      }
    }

    // Olhos
    if (enemy.type == EnemyType.szayel) {
      canvas.drawCircle(Offset(pos.dx - r * 0.38, pos.dy), r * 0.12, Paint()..color = Colors.black);
      canvas.drawCircle(Offset(pos.dx + r * 0.38, pos.dy), r * 0.12, Paint()..color = Colors.black);
    } else if (enemy.type == EnemyType.aaroniero) {
      canvas.drawCircle(Offset(pos.dx - r * 0.35, pos.dy - r * 0.35), r * 0.15, Paint()..color = Colors.black);
      canvas.drawCircle(Offset(pos.dx + r * 0.35, pos.dy - r * 0.35), r * 0.15, Paint()..color = Colors.black);
    } else if (enemy.type == EnemyType.grimmjow) {
      canvas.drawCircle(Offset(pos.dx - r * 0.35, pos.dy - r * 0.25), r * 0.17, Paint()..color = Colors.black);
      canvas.drawCircle(Offset(pos.dx + r * 0.35, pos.dy - r * 0.25), r * 0.17, Paint()..color = Colors.black);
    } else if (enemy.type != EnemyType.menosGrande) {
      canvas.drawCircle(Offset(pos.dx - r * 0.35, pos.dy - r * 0.1), r * 0.2, Paint()..color = Colors.redAccent);
      canvas.drawCircle(Offset(pos.dx + r * 0.35, pos.dy - r * 0.1), r * 0.2, Paint()..color = Colors.redAccent);
    } else {
      canvas.drawCircle(Offset(pos.dx - r * 0.35, pos.dy - r * 0.35), r * 0.18, Paint()..color = Colors.black);
      canvas.drawCircle(Offset(pos.dx + r * 0.35, pos.dy - r * 0.35), r * 0.18, Paint()..color = Colors.black);
    }

    // Marca da Morte (Soi Fon)
    if (enemy.markTimer > 0) {
      canvas.drawCircle(
        pos,
        r + 4,
        Paint()
          ..color = Colors.yellowAccent.withOpacity(0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    // Peso do Wabisuke (Kira): anel roxo mais grosso conforme acumula
    if (enemy.weightStacks > 0) {
      canvas.drawCircle(
        pos,
        r + 2,
        Paint()
          ..color = const Color(0xFFB39DDB).withOpacity(0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0 + enemy.weightStacks * 0.5,
      );
    }

    // Confuso (Shinji): setinhas rosas girando
    if (enemy.isConfused) {
      canvas.drawArc(
        Rect.fromCircle(center: pos, radius: r + 7),
        enemy.confuseTimer * 6,
        pi * 1.2,
        false,
        Paint()
          ..color = const Color(0xFFFFE082)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
    }

    // Veneno (Mayuri)
    if (enemy.poisonTimer > 0) {
      canvas.drawCircle(Offset(pos.dx + r * 0.8, pos.dy - r * 0.8), 3.2, Paint()..color = Colors.purpleAccent);
      canvas.drawCircle(Offset(pos.dx + r * 1.05, pos.dy - r * 0.35), 2.2, Paint()..color = Colors.lightGreenAccent);
    }

    // Barra de vida
    final hpPercent = (enemy.hp / enemy.maxHp).clamp(0.0, 1.0);
    final barWidth = r * (enemy.isBoss ? 2.8 : 2.2);
    final barHeight = enemy.isBoss ? 6.0 : 4.0;
    final barTop = pos.dy - r - (enemy.isBoss ? 14 : 11);
    final barLeft = pos.dx - barWidth / 2;

    canvas.drawRect(
      Rect.fromLTWH(barLeft, barTop, barWidth, barHeight),
      Paint()..color = Colors.red.shade900,
    );
    canvas.drawRect(
      Rect.fromLTWH(barLeft, barTop, barWidth * hpPercent, barHeight),
      Paint()..color = enemy.isBoss ? bossColor(enemy.type) : Colors.greenAccent,
    );

    // Nome do boss
    if (enemy.isBoss) {
      final tp = TextPainter(
        text: TextSpan(
          text: bossName(enemy.type),
          style: TextStyle(color: bossColor(enemy.type), fontSize: 11, fontWeight: FontWeight.bold),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(pos.dx - tp.width / 2, barTop - 15));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
