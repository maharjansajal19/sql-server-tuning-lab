-- E1: Which operator does most of the work? Why no seek? 
SELECT Id, DisplayName FROM dbo.Users WHERE Location = N'India';

-- E2: What join type? Where's the biggest arrow?
SELECT TOP(20) u.DisplayName, COUNT(*) AS answers
FROM dbo.Users u
JOIN dbo.Posts p ON p.OwnerUserId = u.Id
WHERE p.PostTypeId = 2
GROUP BY u.DisplayName 
ORDER BY answers DESC;

-- E3: Is there a Sort? Check its memory grant in Properties (F4).
SELECT Id, DisplayName, Reputation
FROM dbo.Users
ORDER BY Reputation DESC;
