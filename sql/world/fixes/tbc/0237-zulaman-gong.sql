-- Build 8606's Strange Gong requires five active participants.
UPDATE broadcast_text
SET text_male = REPLACE(text_male, 'At least three of you', 'At least five of you')
WHERE id = 24294;
