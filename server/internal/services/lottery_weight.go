package services

var userLevelMinimum = [...]int{0, 50, 150, 500, 1000, 2500, 5000, 8000}

func CalculateUserLevel(exp int) int {
	for i := len(userLevelMinimum) - 1; i > 0; i-- {
		if exp >= userLevelMinimum[i] {
			return i + 1
		}
	}
	return 1
}

func CalculateLotteryWeightByLevel(exp int) int {
	return CalculateUserLevel(exp)
}
