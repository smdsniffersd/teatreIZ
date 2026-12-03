<?php
	
$host = "localhost";
$port = "5432";
$dbname = "teatre";
$user = "postgres";
$password = "";

try {
    $dsn = "pgsql:host=$host;port=$port;dbname=$dbname";
    $pdo = new PDO($dsn, $user, $password);
    
    $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $pdo->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
    $db_connected = true;
    
} catch (PDOException $e) {
    $db_connected = false;
    $db_error = $e->getMessage();
}

?>