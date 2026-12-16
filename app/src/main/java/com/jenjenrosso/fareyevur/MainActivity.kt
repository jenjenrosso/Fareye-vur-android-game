package com.jenjenrosso.fareyevur

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.random.Random

enum class GameState { MENU, PLAYING, GAME_OVER }
enum class HoleContent { EMPTY, MOUSE, GOLDEN_MOUSE, BOMB }

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                Surface(modifier = Modifier.fillMaxSize()) {
                    WhackAMoleGame()
                }
            }
        }
    }
}

@Composable
fun WhackAMoleGame() {
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val prefs = remember { context.getSharedPreferences("whack_a_mole_prefs", Context.MODE_PRIVATE) }

    var gameState by remember { mutableStateOf(GameState.MENU) }
    var score by remember { mutableIntStateOf(0) }
    var highScore by remember { mutableIntStateOf(prefs.getInt("high_score", 0)) }
    var timeLeft by remember { mutableIntStateOf(45) }
    var soundEnabled by remember { mutableStateOf(true) }
    var holes by remember { mutableStateOf(List(9) { HoleContent.EMPTY }) }
    var feedbackText by remember { mutableStateOf("") }

    val toneGenerator = remember {
        try {
            ToneGenerator(AudioManager.STREAM_MUSIC, 80)
        } catch (e: Exception) {
            null
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            toneGenerator?.release()
        }
    }

    // Oyun döngüsü ve zamanlayıcı
    LaunchedEffect(gameState) {
        if (gameState == GameState.PLAYING) {
            // Geri sayım sayacı
            launch {
                while (timeLeft > 0 && gameState == GameState.PLAYING) {
                    delay(1000L)
                    timeLeft -= 1
                }
                if (timeLeft <= 0 && gameState == GameState.PLAYING) {
                    holes = List(9) { HoleContent.EMPTY }
                    gameState = GameState.GAME_OVER
                    if (score > highScore) {
                        highScore = score
                        prefs.edit().putInt("high_score", highScore).apply()
                    }
                }
            }

            // Fare çıkarma mekanizması (süre azaldıkça hızlanır)
            launch {
                while (gameState == GameState.PLAYING) {
                    val spawnDelay = (880L - (45 - timeLeft) * 9L).coerceAtLeast(430L)
                    val newHoles = MutableList(9) { HoleContent.EMPTY }
                    val activeCount = if (timeLeft < 18) 2 else 1
                    val selectedIndices = (0..8).shuffled().take(activeCount)

                    for (idx in selectedIndices) {
                        val roll = Random.nextInt(100)
                        newHoles[idx] = when {
                            roll < 15 -> HoleContent.BOMB
                            roll < 30 -> HoleContent.GOLDEN_MOUSE
                            else -> HoleContent.MOUSE
                        }
                    }
                    holes = newHoles
                    delay(spawnDelay)
                }
            }
        }
    }

    fun startGame() {
        score = 0
        timeLeft = 45
        feedbackText = ""
        holes = List(9) { HoleContent.EMPTY }
        gameState = GameState.PLAYING
    }

    fun onHoleTapped(index: Int) {
        if (gameState != GameState.PLAYING) return
        val content = holes[index]
        if (content == HoleContent.EMPTY) return

        // Çift tıklamayı engellemek için deliği hemen boşalt
        val updated = holes.toMutableList()
        updated[index] = HoleContent.EMPTY
        holes = updated

        when (content) {
            HoleContent.MOUSE -> {
                score += 10
                feedbackText = "+10"
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                if (soundEnabled) toneGenerator?.startTone(ToneGenerator.TONE_PROP_BEEP, 70)
            }
            HoleContent.GOLDEN_MOUSE -> {
                score += 30
                feedbackText = "+30 ALTIN!"
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                if (soundEnabled) toneGenerator?.startTone(ToneGenerator.TONE_PROP_ACK, 120)
            }
            HoleContent.BOMB -> {
                score = (score - 20).coerceAtLeast(0)
                feedbackText = "-20 BOMBA!"
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                if (soundEnabled) toneGenerator?.startTone(ToneGenerator.TONE_PROP_NACK, 200)
            }
            HoleContent.EMPTY -> Unit
        }
    }

    val backgroundBrush = Brush.verticalGradient(
        colors = listOf(Color(0xFF4CAF50), Color(0xFF2E7D32))
    )

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(backgroundBrush)
            .systemBarsPadding()
            .padding(16.dp)
    ) {
        Column(
            modifier = Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            // Üst Bilgi Çubuğu
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0x33000000))
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                StatBadge(label = "SKOR", value = "$score")
                StatBadge(label = "SÜRE", value = "${timeLeft}s", highlight = timeLeft <= 10)
                StatBadge(label = "REKOR", value = "$highScore")
                TextButton(onClick = { soundEnabled = !soundEnabled }) {
                    Text(
                        text = if (soundEnabled) "🔊" else "🔇",
                        fontSize = 22.sp
                    )
                }
            }

            // Anlık Puan Geri Bildirimi
            Text(
                text = feedbackText,
                fontSize = 24.sp,
                fontWeight = FontWeight.ExtraBold,
                color = if (feedbackText.contains("-")) Color(0xFFFFCDD2) else Color(0xFFFFEB3B),
                modifier = Modifier.height(32.dp)
            )

            // 3x3 Oyun Alanı
            Column(
                verticalArrangement = Arrangement.spacedBy(16.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                for (row in 0 until 3) {
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        for (col in 0 until 3) {
                            val index = row * 3 + col
                            MoleHole(
                                content = holes[index],
                                onClick = { onHoleTapped(index) }
                            )
                        }
                    }
                }
            }

            // Alt Bilgi
            Text(
                text = "🐭 +10   |   🌟 +30   |   💣 -20",
                color = Color.White.copy(alpha = 0.9f),
                fontWeight = FontWeight.SemiBold,
                fontSize = 15.sp,
                modifier = Modifier.padding(bottom = 8.dp)
            )
        }

        // Başlangıç ve Oyun Sonu Ekranı (Overlay)
        if (gameState != GameState.PLAYING) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color(0xAA000000)),
                contentAlignment = Alignment.Center
            ) {
                Card(
                    shape = RoundedCornerShape(24.dp),
                    colors = CardDefaults.cardColors(containerColor = Color.White),
                    modifier = Modifier
                        .fillMaxWidth(0.85f)
                        .padding(16.dp)
                ) {
                    Column(
                        modifier = Modifier.padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Text(
                            text = if (gameState == GameState.MENU) "🐭 Fareye Vur!" else "⏱️ Süre Doldu!",
                            fontSize = 28.sp,
                            fontWeight = FontWeight.ExtraBold,
                            color = Color(0xFF1B5E20)
                        )
                        if (gameState == GameState.GAME_OVER) {
                            Text(
                                text = "Skorun: $score",
                                fontSize = 22.sp,
                                fontWeight = FontWeight.Bold,
                                color = Color.DarkGray
                            )
                            Text(
                                text = "En Yüksek Skor: $highScore",
                                fontSize = 16.sp,
                                color = Color.Gray
                            )
                        } else {
                            Text(
                                text = "Delikten çıkan farelere dokun, bombalardan kaç!",
                                fontSize = 15.sp,
                                color = Color.Gray
                            )
                        }
                        Spacer(modifier = Modifier.height(8.dp))
                        Button(
                            onClick = { startGame() },
                            colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF2E7D32)),
                            shape = RoundedCornerShape(14.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(52.dp)
                        ) {
                            Text(
                                text = if (gameState == GameState.MENU) "BAŞLA" else "TEKRAR OYNA",
                                fontSize = 18.sp,
                                fontWeight = FontWeight.Bold
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun StatBadge(label: String, value: String, highlight: Boolean = false) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(
            text = label,
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
            color = Color.White.copy(alpha = 0.75f)
        )
        Text(
            text = value,
            fontSize = 20.sp,
            fontWeight = FontWeight.ExtraBold,
            color = if (highlight) Color(0xFFFF5252) else Color.White
        )
    }
}

@Composable
fun MoleHole(content: HoleContent, onClick: () -> Unit) {
    val scale by animateFloatAsState(
        targetValue = if (content == HoleContent.EMPTY) 0.2f else 1f,
        animationSpec = tween(durationMillis = 120),
        label = "moleScale"
    )

    Box(
        modifier = Modifier
            .size(96.dp)
            .clip(CircleShape)
            .background(Color(0xFF4E342E))
            .border(5.dp, Color(0xFF3E2723), CircleShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onClick
            ),
        contentAlignment = Alignment.Center
    ) {
        if (content != HoleContent.EMPTY) {
            val emoji = when (content) {
                HoleContent.MOUSE -> "🐭"
                HoleContent.GOLDEN_MOUSE -> "🌟"
                HoleContent.BOMB -> "💣"
                HoleContent.EMPTY -> ""
            }
            Text(
                text = emoji,
                fontSize = 46.sp,
                modifier = Modifier.scale(scale)
            )
        }
    }
}
