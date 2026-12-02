// Resultados de "Cultura": une lo que devuelve get_culture_results con las preguntas de la partida. Funciones puras.
// El servidor solo entrega la respuesta correcta de las preguntas ya resueltas para esta persona: aquí no se oculta nada.

// raw: un elemento de results.questions. options: opciones ya localizadas [{ position, text }].
export function buildQuestionResult(raw, { options, lang, userId }) {
  if (!raw) return null;
  const correctUserIds = raw.correct_user_ids ?? [];
  return {
    correctPosition: raw.correct_position,
    correctText: options.find((option) => option.position === raw.correct_position)?.text ?? '',
    explanation: raw[`explanation_${lang}`] ?? '',
    mineCorrect: correctUserIds.includes(userId),
    partnerCorrect: correctUserIds.some((id) => id !== userId),
  };
}

// Resultado compartido: aciertos entre las dos personas sobre las respuestas ya reveladas. null si no hay datos.
export function describeScore(results) {
  if (!results || !Number.isFinite(results.answers_total) || results.answers_total === 0) return null;
  return { correct: results.correct_total, answered: results.answers_total };
}
